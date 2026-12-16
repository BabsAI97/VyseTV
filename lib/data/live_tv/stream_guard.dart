// Keeps a live channel playing, and says why when it can't (plans/stream-resilience-2026-12-16.md).
//
// What the feed gives decides what is here. A playlist line is one address, a raw MPEG-TS
// stream on one host (/live/<user>/<pass>/<id>.ts): no second address to fail over to, no
// quality levels to step down, no other host to pick. So this does the four things that a
// single-address stream allows:
//  - reconnect: mpv is told to reconnect a dropped connection by itself and to give up on a
//    silent one after 15 s, not 60; and when the picture still stalls or the engine reports an
//    error, the same address is opened again, with a growing wait between tries (the provider
//    keeps one connection per line, and frees an old one a few seconds late);
//  - buffer: nothing changes while a channel plays well (no added start delay). Each stall is
//    counted; a link that keeps stalling gets a bigger read-ahead and a longer wait before it
//    resumes after one (and so a short pre-roll when the channel is next opened), in steps, and
//    steps back down after ten quiet minutes;
//  - tell: a link that keeps stalling is measured (link_probe.dart) and the verdict said once.
// The watch is plain Dart on a timer, so it behaves the same on every engine. The buffer is mpv's
// (Media3, webOS and Tizen size their own).
import 'dart:async';

import 'link_probe.dart';

/// What the player is doing, as the watch asks.
class LiveSnapshot {
  const LiveSnapshot({required this.wantPlaying, required this.buffering, required this.position});

  /// The viewer wants it playing (not paused, not stopped, not left).
  final bool wantPlaying;
  final bool buffering;
  final Duration position;
}

/// mpv settings per buffer step. Step 0 is mpv's own, so they are not sent.
class BufferStep {
  const BufferStep(this.readAheadSecs, this.pauseWaitSecs);
  final int readAheadSecs;
  final int pauseWaitSecs;

  /// 0: as mpv ships. 1 to 3: stalls seen. Capped at a minute: a live stream is 2 to 8 Mbps, so
  /// that is at most about 60 MB, inside what an Android TV lets mpv hold.
  static const steps = [BufferStep(0, 0), BufferStep(20, 3), BufferStep(40, 6), BufferStep(60, 10)];
}

class LiveStreamGuard {
  LiveStreamGuard({
    required this.snapshot,
    required this.reopen,
    required this.setProperty,
    required this.measure,
    this.onVerdict,
    this.onGiveUp,
    this.tick = const Duration(seconds: 1),
    this.startupPatience = 20,
    this.stallPatience = 8,
    this.maxTries = 5,
    this.tryGaps = const [0, 2, 4, 8, 15],
  });

  final LiveSnapshot Function() snapshot;

  /// Opens the channel again (the same address).
  final Future<void> Function() reopen;

  /// Sets an engine property; a failure (an engine without it) is ignored here.
  final Future<void> Function(String name, String value) setProperty;

  /// Measures the link and says what looks wrong (link_probe.dart).
  final Future<LinkVerdict> Function() measure;

  final void Function(LinkVerdict verdict)? onVerdict;

  /// Every try is spent: the page shows its error card.
  final void Function()? onGiveUp;

  final Duration tick;

  /// Seconds a freshly opened channel may take to show its first picture before it is opened again.
  final int startupPatience;

  /// Seconds a channel that was playing may stand still before it is opened again.
  final int stallPatience;
  final int maxTries;

  /// Seconds to wait before try 1, 2, ... after an engine error.
  final List<int> tryGaps;

  Timer? _timer;
  Timer? _errorTimer;
  Duration _last = Duration.zero;
  int _stuck = 0; // seconds without a picture moving
  int _healthy = 0; // seconds of playing in a row
  int _clock = 0; // seconds since start()
  bool _everPlayed = false; // since the last open
  bool _inStall = false;
  int _tries = 0;
  int _sinceTry = 0;
  bool _busy = false; // a reopen is under way
  bool _gaveUp = false;
  bool _measuring = false;
  int _lastMeasure = -1000;
  final _stalls = <int>[]; // clock seconds of each stall
  int _step = 0;
  int _lastStall = 0;

  int get step => _step;
  int get tries => _tries;
  int get stallCount => _stalls.length;
  bool get gaveUp => _gaveUp;

  /// Starts watching (the page opened). Safe to call twice.
  void start() => _timer ??= Timer.periodic(tick, (_) => _check());

  void stop() {
    _timer?.cancel();
    _timer = null;
    _errorTimer?.cancel();
    _errorTimer = null;
  }

  /// A different channel, or the viewer pressed Retry: the counts start again. (The buffer step
  /// stays: it is about the link, not the channel.)
  void channelChanged() {
    _errorTimer?.cancel();
    _errorTimer = null;
    _tries = 0;
    _sinceTry = 0;
    _stuck = 0;
    _healthy = 0;
    _everPlayed = false;
    _inStall = false;
    _gaveUp = false;
    _busy = false;
  }

  /// Said before every open: the engine's settings for this link. A channel that plays well is
  /// opened with mpv's own buffer and no wait.
  Future<void> prepare() async {
    // (a dropped connection comes back by itself, and a silent one is let go after 15 s; the
    // stall watch below is the second line)
    await _set('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=3');
    await _set('network-timeout', '15');
    if (_step > 0) {
      final s = BufferStep.steps[_step];
      await _set('cache', 'yes');
      await _set('cache-secs', '${s.readAheadSecs}');
      await _set('demuxer-readahead-secs', '${s.readAheadSecs}');
      await _set('cache-pause-wait', '${s.pauseWaitSecs}');
      // a short pre-roll on a link that has been stalling
      await _set('cache-pause-initial', 'yes');
    }
  }

  Future<void> _set(String k, String v) async {
    try {
      await setProperty(k, v);
    } catch (_) {
      // an engine without it
    }
  }

  /// The engine said the channel failed. True: it is being tried again (keep the error card
  /// down). False: no tries left, show it.
  bool failed() {
    if (_gaveUp) return false;
    if (_tries >= maxTries) return _giveUp();
    if (_errorTimer != null || _busy) return true;
    final gap = tryGaps[_tries.clamp(0, tryGaps.length - 1)];
    _errorTimer = Timer(Duration(seconds: gap), () {
      _errorTimer = null;
      unawaited(_retry());
    });
    return true;
  }

  bool _giveUp() {
    if (!_gaveUp) {
      _gaveUp = true;
      onGiveUp?.call();
      unawaited(_diagnose(force: true));
    }
    return false;
  }

  Future<void> _retry() async {
    if (_busy || _gaveUp) return;
    _busy = true;
    _tries++;
    _sinceTry = 0;
    _stuck = 0;
    _everPlayed = false;
    try {
      // (reopen says prepare() itself, as every open does)
      await reopen();
    } catch (_) {
      // the engine says so by its error stream, which comes back to failed()
    } finally {
      _busy = false;
    }
  }

  void _check() {
    _clock++;
    final s = snapshot();
    if (!s.wantPlaying || _gaveUp) {
      _stuck = 0;
      _last = s.position;
      return;
    }
    final moved = s.position - _last >= const Duration(milliseconds: 200);
    _last = s.position;
    _sinceTry++;
    if (moved && !s.buffering) {
      _everPlayed = true;
      _stuck = 0;
      _inStall = false;
      _healthy++;
      // a stretch of good playing wipes the tries; ten quiet minutes lower the buffer step
      if (_healthy >= 20) _tries = 0;
      if (_step > 0 && _clock - _lastStall >= 600) {
        _step--;
        _lastStall = _clock;
      }
      return;
    }
    _healthy = 0;
    if (_busy) return;
    _stuck++;
    final patience = _everPlayed ? stallPatience : startupPatience;
    if (_everPlayed && !_inStall && _stuck >= 3) {
      _inStall = true;
      _stalled();
    }
    if (_stuck >= patience && _errorTimer == null) {
      if (_tries >= maxTries) {
        _giveUp();
      } else {
        unawaited(_retry());
      }
    }
  }

  /// One stall (a picture that stood still for 3 s): counts toward the buffer step and, when
  /// they come in a run, the measurement.
  void _stalled() {
    _stalls.add(_clock);
    _lastStall = _clock;
    _stalls.removeWhere((t) => _clock - t > 180);
    final want = _stalls.length >= 6 ? 3 : (_stalls.length >= 4 ? 2 : (_stalls.length >= 2 ? 1 : 0));
    if (want > _step) _step = want;
    if (_stalls.length >= 2) unawaited(_diagnose());
  }

  Future<void> _diagnose({bool force = false}) async {
    if (_measuring || _clock - _lastMeasure < (force ? 15 : 90)) return;
    _measuring = true;
    _lastMeasure = _clock;
    try {
      final v = await measure();
      onVerdict?.call(v);
    } catch (_) {
      // nothing to say that is true
    } finally {
      _measuring = false;
    }
  }

  void dispose() => stop();
}
