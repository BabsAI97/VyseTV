// Live channel resilience (lib/data/live_tv/stream_guard.dart, link_probe.dart), 2026-12-16.
// The feed is one raw-TS address per channel, so what is tested is what that allows: a stalled
// picture is opened again with growing waits then given up on, a link that keeps stalling gets
// a bigger buffer in steps (and a channel that plays well none), and the numbers say whether it
// is the Wi-Fi, the internet or the channel's server. Timers run on the test's clock.
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/live_tv/link_probe.dart';
import 'package:vyse_tv/data/live_tv/stream_guard.dart';

void main() {
  late LiveSnapshot now;
  late List<String> log;
  late Map<String, String> props;
  late LiveStreamGuard guard;
  var gaveUp = 0;
  final verdicts = <LinkVerdict>[];

  LiveStreamGuard make({int maxTries = 5}) => LiveStreamGuard(
        snapshot: () => now,
        reopen: () async => log.add('reopen'),
        setProperty: (k, v) async => props[k] = v,
        measure: () async => const LinkVerdict(LinkCause.wifi, 'Weak Wi-Fi', ''),
        onVerdict: verdicts.add,
        onGiveUp: () => gaveUp++,
        maxTries: maxTries,
      );

  setUp(() {
    now = const LiveSnapshot(wantPlaying: true, buffering: false, position: Duration.zero);
    log = [];
    props = {};
    gaveUp = 0;
    verdicts.clear();
    guard = make();
  });

  /// Plays for [secs] seconds (the position moves), or stands still.
  Future<void> run(WidgetTester t, int secs, {required bool moving, bool buffering = false}) async {
    for (var i = 0; i < secs; i++) {
      final p = moving ? now.position + const Duration(seconds: 1) : now.position;
      now = LiveSnapshot(wantPlaying: true, buffering: buffering, position: p);
      await t.pump(const Duration(seconds: 1));
    }
  }

  group('a channel that plays well', () {
    testWidgets('is left alone: no reopen, no buffer change, no measuring', (t) async {
      guard.start();
      await guard.prepare();
      await run(t, 120, moving: true);
      expect(log, isEmpty);
      expect(guard.step, 0);
      expect(props.containsKey('cache-secs'), isFalse, reason: "mpv's own buffer, no start wait");
      expect(props.containsKey('cache-pause-initial'), isFalse);
      expect(props['stream-lavf-o'], contains('reconnect=1'));
      expect(props['network-timeout'], '15');
      expect(verdicts, isEmpty);
      guard.stop();
    });

    testWidgets('a slow start is given 20 s before it is opened again', (t) async {
      guard.start();
      await run(t, 19, moving: false, buffering: true);
      expect(log, isEmpty);
      await run(t, 2, moving: false, buffering: true);
      expect(log, ['reopen']);
      guard.stop();
    });

    testWidgets('paused is not a stall', (t) async {
      guard.start();
      now = const LiveSnapshot(wantPlaying: false, buffering: false, position: Duration.zero);
      await t.pump(const Duration(seconds: 60));
      expect(log, isEmpty);
      guard.stop();
    });
  });

  group('a channel that freezes', () {
    testWidgets('is opened again after 8 s, and the tries are given up after five', (t) async {
      guard.start();
      await run(t, 5, moving: true);
      await run(t, 9, moving: false);
      expect(log, ['reopen'], reason: 'one reopen, 8 s into the freeze');
      // it never comes back: the startup wait (20 s) applies after each reopen
      await run(t, 400, moving: false, buffering: true);
      expect(log.length, 5);
      expect(gaveUp, 1);
      expect(guard.gaveUp, isTrue);
      guard.stop();
    });

    testWidgets('a stretch of good playing gives the tries back', (t) async {
      guard.start();
      await run(t, 5, moving: true);
      await run(t, 9, moving: false);
      expect(guard.tries, 1);
      await run(t, 25, moving: true);
      expect(guard.tries, 0);
      guard.stop();
    });

    testWidgets('an engine error is retried after 0, 2, 4, 8, 15 s, then shown', (t) async {
      expect(guard.failed(), isTrue);
      await t.pump(const Duration(milliseconds: 10));
      expect(log, ['reopen']);
      guard.channelChanged();
      var shown = false;
      for (var i = 0; i < 8 && !shown; i++) {
        await guard.prepare();
        if (!guard.failed()) shown = true;
        await t.pump(const Duration(seconds: 20));
      }
      expect(shown, isTrue);
      expect(log.length, 1 + 5);
      expect(gaveUp, 1);
    });
  });

  group('a link that keeps stalling', () {
    Future<void> stall(WidgetTester t) async {
      await run(t, 10, moving: true);
      await run(t, 4, moving: false); // a stall, but short of the 8 s that reopens it
      await run(t, 1, moving: true);
    }

    testWidgets('gets a bigger buffer in steps, a pre-roll on the next open, and one measurement', (t) async {
      guard.start();
      await stall(t);
      expect(guard.step, 0, reason: 'one stall is not a pattern');
      await stall(t);
      expect(guard.step, 1);
      await guard.prepare();
      expect(props['demuxer-readahead-secs'], '20');
      expect(props['cache-pause-wait'], '3');
      expect(props['cache-pause-initial'], 'yes');
      await t.pump(const Duration(milliseconds: 10));
      expect(verdicts, hasLength(1));
      await stall(t);
      await stall(t);
      expect(guard.step, 2);
      await stall(t);
      await stall(t);
      expect(guard.step, 3);
      await guard.prepare();
      expect(props['demuxer-readahead-secs'], '60', reason: 'never more than a minute');
      expect(log, isEmpty, reason: 'short stalls clear by themselves: no reopen');
      guard.stop();
    });

    testWidgets('steps back down after ten quiet minutes', (t) async {
      guard.start();
      await stall(t);
      await stall(t);
      expect(guard.step, 1);
      await run(t, 610, moving: true);
      expect(guard.step, 0);
      guard.stop();
    });
  });

  group('what the numbers say', () {
    test('a router that is slow or drops answers: Wi-Fi', () {
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 180, internetMbps: 50, sourceMs: 40)).cause, LinkCause.wifi);
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 5, routerLoss: .4, internetMbps: 50, sourceMs: 40)).cause, LinkCause.wifi);
    });
    test('a good router and a slow or failed download: internet', () {
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 4, internetMbps: 2.5, sourceMs: 40)).cause, LinkCause.internet);
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 4, internetFailed: true, sourceFailed: true)).cause, LinkCause.internet);
    });
    test('everything near is fine and the channel server is slow or gone: source', () {
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 4, internetMbps: 80, sourceMs: 4000)).cause, LinkCause.source);
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 4, internetMbps: 80, sourceFailed: true)).cause, LinkCause.source);
    });
    test('all fine: likely the feed; no numbers: says so', () {
      expect(LinkProbe.classify(const LinkMeasure(routerMs: 4, internetMbps: 80, sourceMs: 60)).headline, 'Likely the channel itself');
      expect(LinkProbe.classify(const LinkMeasure()).cause, LinkCause.unknown);
    });
    test('mobile data has no router: the internet number decides', () {
      expect(LinkProbe.classify(const LinkMeasure(internetMbps: 3, sourceMs: 50)).cause, LinkCause.internet);
    });
  });
}
