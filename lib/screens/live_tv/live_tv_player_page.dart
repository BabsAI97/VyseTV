import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/theme.dart';
import '../../data/discord/discord_status.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/player_engine.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../data/live_tv/link_probe.dart';
import '../../data/live_tv/stream_guard.dart';
import '../../data/party/party_live.dart';
import '../../data/party/rooms.dart';
import '../../data/party/watch_party.dart';
import '../../models/iptv/iptv_models.dart';
import '../../mpv/mpv.dart';
import '../../data/app_settings.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../widgets/audiobook_widgets.dart' show SeekBar;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../player/picture_shape.dart';
import '../player/picture_shape_button.dart';
import '../player/volume_slider.dart';
import '../party/rooms_view.dart' show openRoom;
import '../shell/shell.dart' show WindowBar;
import 'guide_screen.dart';

Future<void> openLivePlayer(BuildContext context, List<LiveItem> items, int index) {
  final tab = Navigator.of(context); // the room opens here, beside the rail
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => LiveTvPlayerPage(items: items, index: index, tab: tab),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
}

/// Full-screen video. Controls fade after a few idle seconds. Space plays / pauses, ↑ ↓ change
/// channel, F toggles full screen, M mutes, C shows the channel list, Guide opens the guide,
/// Esc leaves.
///
/// With a D-pad it has the film player's two states (see DpadPicture). The picture in charge:
/// Up and Down change channel as always (and a remote's channel keys do too), OK brings the
/// controls up. The controls shown: arrows move between them, Back hides them, Back again
/// leaves. The channel list opens in place and keeps the arrows while it is open.
class LiveTvPlayerPage extends StatefulWidget {
  const LiveTvPlayerPage({super.key, required this.items, required this.index, this.tab});
  final List<LiveItem> items;
  final int index;
  final NavigatorState? tab;

  @override
  State<LiveTvPlayerPage> createState() => _LiveTvPlayerPageState();
}

class _LiveTvPlayerPageState extends State<LiveTvPlayerPage> with WidgetsBindingObserver {
  /// Android stopped the app (Home, the TV going to sleep): the channel stops playing, as a
  /// film does. (Not in picture-in-picture, where the app is only paused.)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (Pip.active.value || !_playing) return;
    unawaited(_player.pause());
  }

  // On an Android TV: Media3 unless Settings says mpv (PlayerEngine). A channel it can't play
  // is handed to mpv by its plugin.
  late final _player = Player(useExoPlayer: PlayerEngine.forFullScreen);

  /// Opens run one at a time. A highlight that moved on, or Back restoring the
  /// channel the guide opened on, must not lose to an older open that finishes later.
  int _tuneGen = 0;
  Future<void> _tuneTail = Future<void>.value();
  bool _closed = false;
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);
  /// Playing and buffering tick often on a stalling stream. Only the spinner
  /// and the play icon listen, so the video surface and the channel list do not.
  final _playingN = ValueNotifier(false);
  final _bufferingN = ValueNotifier(true);
  bool get _playing => _playingN.value;
  bool get _buffering => _bufferingN.value;

  late int _index = widget.index;
  bool _chrome = true;
  bool _list = false;
  bool _fullscreen = false;
  bool _sharing = false;
  bool _guideOpen = false;
  double _volume = 100;
  double _lastVolume = 100;
  String? _error;
  LinkVerdict? _verdict; // what looks wrong when it keeps stalling (stream_guard.dart)
  Future<List<EpgEntry>>? _epg;
  Timer? _hide;

  /// Stays on screen after the other controls hide, so Guide is still a click
  /// away when the remote's Guide key never arrives. Idle must not pull focus
  /// off it.
  final _guideFocus = FocusNode(debugLabel: 'live guide');

  LiveItem get _item => widget.items[_index];

  // Keeps the channel playing and says why when it can't (stream_guard.dart). The buffer and
  // reconnect settings are mpv's; the others (Media3, webOS, Tizen) size their own.
  late final _guard = LiveStreamGuard(
    snapshot: () => LiveSnapshot(wantPlaying: mounted && !_sharing && _error == null && (_playing || _buffering), buffering: _buffering, position: _position.value),
    reopen: () => _open(retry: true),
    setProperty: (k, v) => _player.playerType == 'mpv' ? _player.setProperty(k, v) : Future<void>.value(),
    measure: () => LinkProbe.run(_item.url),
    onVerdict: (v) {
      if (!mounted) return;
      setState(() => _verdict = v);
      showToast(context, Text('${v.headline}. ${v.detail}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.network_check_rounded);
    },
    onGiveUp: () {
      if (mounted) setState(() => _error ??= 'The channel stopped sending video.');
    },
  );

  // The picture's shape (the button beside the controls; the film player's Aspect ratio): Fit,
  // Fill or Stretch as last picked on this device, a fixed shape until the player closes.
  PictureShape _shape = rememberedPictureShape();
  final _videoBox = GlobalKey();

  Size? get _box => (_videoBox.currentContext?.findRenderObject() as RenderBox?)?.size;

  void _nextShape() {
    final s = nextPictureShape(_shape);
    keepPictureShape(s);
    setState(() => _shape = s);
    unawaited(applyPictureShape(_player, s, _box));
    _poke();
  }

  late final _picture = DpadPicture(
    debugLabel: 'live player',
    // Up and Down are the picture's own (they change channel), and for something that is
    // not live so are Left and Right (they seek)
    ownsKey: (key) => key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown || !_item.live,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  final _listRegion = DpadRegionNode(debugLabel: 'channels');

  /// OK (and for a live channel Left or Right) on the picture: the controls come up and,
  /// with a D-pad, focus goes onto them, Play first, or into the channel list if it is open.
  void _enterControls() {
    _poke();
    _picture.toControls(shown: () => mounted && _chrome);
  }

  void _seekBy(int seconds) {
    final to = _position.value + Duration(seconds: seconds);
    _player.seek(to < Duration.zero ? Duration.zero : to);
    _poke();
  }

  /// Back by key. One thing per press. With a D-pad: close the channel list if it is open,
  /// else hide the controls and return to the picture; otherwise what Back always did.
  void _backKey() {
    if (_list && DpadPicture.dpad) return setState(() => _list = false);
    // Guide stays up after the chrome hides, so Back on it returns to the picture
    // instead of leaving the player.
    if (_picture.backToPicture()) {
      if (_chrome) {
        _hide?.cancel();
        setState(() => _chrome = false);
      }
      return;
    }
    _back();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Settings > Appearance, on a phone or tablet: sideways from the start (off: as it's held)
    if (_turnable && AppSettings.playSideways.value) {
      _turned = true;
      unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]));
    }
    _subs
      ..add(_player.streams.playing.listen((v) {
        _playingN.value = v;
        _discord();
      }))
      ..add(_player.streams.buffering.listen((v) => _bufferingN.value = v))
      ..add(_player.streams.position.listen((p) {
        // per-frame updates would rebuild the seek bar 60 times a second
        if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
        // (a film from a portal has a bar on Discord too: where it is, now and then, for seeks)
        if (!_item.live && DateTime.now().difference(_toldDiscord) > const Duration(seconds: 10)) _discord();
      }))
      ..add(_player.streams.duration.listen((d) => _duration.value = d))
      ..add(_player.streams.error.listen((e) {
        // tried again by itself (a growing wait, five times) before the error card comes up
        if (_guard.failed()) {
          _bufferingN.value = true;
          return;
        }
        setState(() => _error = e.message);
      }));
    _guard.start();
    LiveFavorites.load();
    // After the first frame: claiming focus updates the shell's mini player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open();
    });
    _picture.attach();
    _poke();
  }

  // ── turning the screen (a phone or a tablet in the hand), as the film player does ──

  bool _turned = false;

  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

  /// The screen turns the other way and stays so while the channel is open, even with the
  /// phone's rotation lock on.
  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  @override
  void dispose() {
    _closed = true;
    _tuneGen++;
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _guard.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _playingN.dispose();
    _bufferingN.dispose();
    // the phone follows its own rotation setting again
    if (_turned) unawaited(SystemChrome.setPreferredOrientations(const []));
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    DiscordStatus.channel.hide(this);
    _picture.dispose();
    _guideFocus.dispose();
    _listRegion.dispose();
    _player.dispose();
    _position.dispose();
    _duration.dispose();
    super.dispose();
  }

  /// When this channel was tuned in, and when Discord was last told (data/discord).
  DateTime _tunedAt = DateTime.now();
  DateTime _toldDiscord = DateTime.fromMillisecondsSinceEpoch(0);

  /// Your Discord status, on a computer: the channel, and how long it has been on.
  void _discord() {
    if (!DiscordStatus.here || !mounted) return;
    _toldDiscord = DateTime.now();
    final it = _item;
    DiscordStatus.channel.show(
      this,
      NowChannel(
        name: it.title,
        logo: discordImage(it.logo),
        live: it.live,
        paused: !_playing && !_buffering,
        since: _tunedAt,
        position: _position.value,
        duration: _duration.value,
        at: _toldDiscord,
      ),
    );
  }

  /// Everyone in your room watches this channel through one connection, on the relay. This player
  /// lets go of it first: most providers allow one at a time, and some take a while to free the
  /// slot, so the relay keeps trying for about half a minute. If it can't get in, this device
  /// opens the channel and sends it to the relay instead.
  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final nav = Navigator.of(context);
    final item = _item;
    showToast(context, const Text('Freeing the channel for your room. This can take up to a minute.', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.groups_rounded);
    try {
      await _player.stop();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await PartyLive.host(
        url: item.url,
        title: item.title,
        logo: item.logo,
        onUploading: () {
          if (!mounted) return;
          showToast(context, const Text("Our server couldn't open this channel. Sending it from your device instead.", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.upload_rounded);
        },
      );
    } on LiveShareError catch (e) {
      if (!mounted) return;
      setState(() => _sharing = false);
      showToast(context, Text(e.message, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      unawaited(_open());
      return;
    }
    if (!mounted) return; // they left while it opened: the room has it anyway
    nav.pop();
    await openRoom(widget.tab ?? nav, theater: true);
  }

  /// [retry]: the guard is opening the same channel again (its count of tries goes on).
  ///
  /// Opens are queued. The guide retunes as the highlight moves, and Back must
  /// restore the channel from when the guide opened even if a retune is still connecting.
  Future<void> _open({bool retry = false}) {
    if (_closed || !mounted) return Future<void>.value();
    final gen = retry ? _tuneGen : ++_tuneGen;
    if (!retry) _guard.channelChanged();
    AudioFocus.claim(this, _player.pause);
    _bufferingN.value = true;
    setState(() {
      _error = null;
      if (!retry) _verdict = null;
      _epg = _item.epg?.call();
    });
    _tunedAt = DateTime.now();
    _discord();
    final run = _tuneTail.then((_) => _openAt(gen));
    _tuneTail = run.catchError((Object _) {});
    return run;
  }

  Future<void> _openAt(int gen) async {
    if (_closed || !mounted || gen != _tuneGen) return;
    try {
      // (Media3 introduces itself to the provider the way mpv does, so a line that plays on one
      // plays on the other. An LG TV's player too: it cannot be told what to call itself, so
      // the channel is asked for through the relay on this device, which says it for it.)
      final asMpv = _player.playerType == 'exoplayer' || _player.playerType == 'webos' || _player.playerType == 'tizen';
      await _guard.prepare();
      if (_closed || !mounted || gen != _tuneGen) return;
      await _player.open(Media(_item.url, headers: asMpv ? const {'User-Agent': 'libmpv'} : null));
      // (said again for each channel: a new file is a new picture to the engines)
      if (_closed || !mounted || gen != _tuneGen) return;
      unawaited(applyPictureShape(_player, _shape, _box));
    } catch (e) {
      if (!_closed && mounted && gen == _tuneGen) setState(() => _error = '$e');
    }
  }

  void _zap(int dir) {
    if (_guideOpen || widget.items.length < 2) return;
    _index = (_index + dir) % widget.items.length;
    _open();
    _poke();
  }

  void _toggle() {
    if (!_playing) AudioFocus.claim(this, _player.pause);
    _player.playOrPause();
    _poke();
  }

  void _setVolume(double v) {
    setState(() => _volume = v.clamp(0.0, volumeTopOf(_player)));
    _player.setVolume(_volume);
  }

  void _mute() {
    if (_volume > 0) {
      _lastVolume = _volume;
      _setVolume(0);
    } else {
      _setVolume(_lastVolume == 0 ? 100 : _lastVolume);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    setState(() {});
  }

  /// Guide opens over this picture. The same player moves into the corner and
  /// retunes to the highlighted row. Back returns to the channel that was on.
  /// OK keeps whatever that row already tuned.
  ///
  /// Flutter's logical Guide key is Android KEYCODE_GUIDE (172) and the DOM key
  /// "Guide". Rabbit Ears never bound a Guide key. webOS's own code 458 is not
  /// in Flutter's keyboard map, so an LG remote may not arrive as this key.
  Future<void> _openGuide() async {
    if (_guideOpen || widget.items.isEmpty) return;
    final returnTo = _index;
    setState(() => _guideOpen = true);
    unawaited(_fitPicture());
    try {
      final picked = await openTvGuide(
        context,
        items: widget.items,
        index: _index,
        fullscreen: _fullscreen,
        onHighlight: _previewChannel,
      );
      if (!mounted) return;
      if (picked == null) {
        if (_index != returnTo) {
          _index = returnTo;
          unawaited(_open());
        }
      } else if (picked >= 0 && picked < widget.items.length && picked != _index) {
        _index = picked;
        unawaited(_open());
      }
      _poke();
    } finally {
      if (mounted) {
        setState(() => _guideOpen = false);
        unawaited(_fitPicture());
      } else {
        _guideOpen = false;
      }
    }
  }

  /// The guide asks for the row that stayed highlighted. Same channel: leave the stream alone.
  void _previewChannel(int index) {
    if (_closed || !mounted || !_guideOpen) return;
    if (index < 0 || index >= widget.items.length || index == _index) return;
    _index = index;
    unawaited(_open());
  }

  Future<void> _fitPicture() async {
    await WidgetsBinding.instance.endOfFrame;
    if (_closed || !mounted) return;
    unawaited(applyPictureShape(_player, _shape, _box));
  }

  Widget _videoLayer() {
    final picture = KeyedSubtree(key: _videoBox, child: VyseVideo(player: _player));
    if (!_guideOpen) return Positioned.fill(child: picture);
    final size = MediaQuery.sizeOf(context);
    final top = (_fullscreen ? 0.0 : Layout.windowChrome(context)) + 12;
    final rect = guidePreviewLayout(size, top: top, channelCol: guideChannelColumn(context)).rect;
    return Positioned.fromRect(
      rect: rect,
      child: ValueListenableBuilder<bool>(
        valueListenable: _bufferingN,
        builder: (context, buffering, child) => Stack(fit: StackFit.expand, children: [
          child!,
          if (buffering && _error == null)
            const Center(child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))),
          if (_error != null) const Center(child: Icon(Icons.error_outline_rounded, color: Colors.white, size: 28)),
        ]),
        child: picture,
      ),
    );
  }

  void _back() {
    if (_fullscreen) {
      _toggleFullscreen();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  /// Double-click is worked out by hand: a GestureDetector onDoubleTap holds every click on the
  /// screen (buttons included) for ~300ms while it waits for a second one.
  DateTime? _lastTap;
  bool _isDoubleTap() {
    final now = DateTime.now();
    final hit = _lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 300);
    _lastTap = hit ? null : now;
    return hit;
  }

  /// Shows the controls and restarts the idle timer.
  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing && !_list) {
        setState(() => _chrome = false);
        // Guide stays shown and focusable. Anything else that hid must not keep focus.
        if (!_guideFocus.hasFocus) _picture.toPicture();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final top = _fullscreen ? 0.0 : Layout.windowChrome(context);
    final seek = AppSettings.seekSeconds.value;
    // the channel list opened or closed since the last build: focus follows it
    _picture.menuIs(_list ? _listRegion : null, returned: _poke);
    return CallbackShortcuts(
      bindings: {
        // Back: Escape, a remote's Back, a controller's B. Held, it is still one Back.
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.space): _toggle,
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyM): _mute,
        const SingleActivator(LogicalKeyboardKey.keyC): () => setState(() => _list = !_list),
        // a remote's own keys, wherever focus is
        const SingleActivator(LogicalKeyboardKey.channelUp, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.channelDown, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.guide, includeRepeats: false): _openGuide,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _toggle,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _toggle();
        },
        // With focus on the picture (the controls hidden, or a mouse in charge) Up and Down
        // change channel, as always. With focus on a control they move between controls.
        if (_picture.onPicture) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _zap(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _zap(1),
          if (_item.live) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft, includeRepeats: false): _enterControls,
            const SingleActivator(LogicalKeyboardKey.arrowRight, includeRepeats: false): _enterControls,
          } else ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-seek),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(seek),
          },
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _enterControls,
        },
      },
      child: Focus(
        focusNode: _picture.node,
        autofocus: true,
        child: Scaffold(
          // Transparent: the video is a native surface *behind* Flutter (the player).
          backgroundColor: Colors.transparent,
          body: MouseRegion(
            cursor: _chrome ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: (_) => _poke(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_isDoubleTap()) {
                  _toggleFullscreen();
                } else if (_chrome) {
                  setState(() => _chrome = false);
                } else {
                  _poke();
                }
              },
              child: Stack(children: [
                _videoLayer(),
                ValueListenableBuilder<bool>(
                  valueListenable: _bufferingN,
                  builder: (context, buffering, _) => !_guideOpen && buffering && _error == null
                      ? Center(child: SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 2.6, color: VyseColors.accent)))
                      : const SizedBox.shrink(),
                ),
                if (!_guideOpen && _error != null) Center(child: _errorCard()),
                // Top: back, title, LIVE. Hidden while the guide is open so the
                // controls do not paint over the corner picture. Guide itself stays
                // after the 4s hide: the LG Guide key may never arrive.
                if (!_guideOpen)
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, top + 12, phone ? 12 : 24, 0),
                      child: DpadRail(
                        onEdge: _picture.toWindowBar,
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(
                            child: _fade(
                              Container(
                                padding: const EdgeInsets.only(bottom: 40),
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [Color(0xCC000000), Color(0x00000000)],
                                  ),
                                ),
                                child: Row(children: [
                        GlassIconButton(icon: Icons.arrow_back_rounded, label: 'Back (Esc)', size: 40, onTap: _back),
                        const SizedBox(width: 14),
                        if (_item.logo != null && _item.logo!.isNotEmpty) ...[
                          SizedBox(width: 44, height: 32, child: NetImage(url: _item.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 44))),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(_item.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            if (_item.subtitle != null)
                              Text(_item.subtitle!,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
                          ]),
                        ),
                        if (_item.live) const _LiveBadge(),
                        // Its star, for a channel from a portal, a playlist or the Favorites list.
                        // (Only a portal's had one, and only in the portal's own list.)
                        if (_item.favoriteKey case final key?) ...[
                          const SizedBox(width: 10),
                          ValueListenableBuilder<Set<String>>(
                            valueListenable: LiveFavorites.ids,
                            builder: (context, ids, _) {
                              final on = ids.contains(key);
                              return GlassIconButton(
                                icon: on ? Icons.star_rounded : Icons.star_border_rounded,
                                label: on ? 'Remove from favorites' : 'Add to favorites',
                                size: 40,
                                onTap: () => LiveFavorites.toggleChannel(FavoriteChannel(key: key, title: _item.title, url: _item.url, logo: _item.logo, from: _item.subtitle)),
                              );
                            },
                          ),
                        ],
                        if (_item.live && Rooms.mine.value != null && WatchParty.canControl) ...[
                          const SizedBox(width: 10),
                          _sharing
                              ? const SizedBox.square(dimension: 40, child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)))
                              : GlassIconButton(icon: Icons.groups_rounded, label: 'Watch with my room', size: 40, onTap: _share),
                        ],
                        if (_turnable) ...[
                          const SizedBox(width: 10),
                          Builder(builder: (context) {
                            final sideways = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
                            return GlassIconButton(
                              icon: sideways ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
                              label: sideways ? 'Turn upright' : 'Turn sideways',
                              size: 40,
                              onTap: _turn,
                            );
                          }),
                        ],
                        if (widget.items.length > 1) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.list_rounded,
                            label: 'Channels (C)',
                            size: 40,
                            onTap: () => setState(() => _list = !_list),
                          ),
                        ],
                                ]),
                              ),
                            ),
                          ),
                          if (widget.items.length > 1) ...[
                            const SizedBox(width: 10),
                            Focus(
                              focusNode: _guideFocus,
                              skipTraversal: true,
                              canRequestFocus: false,
                              child: GlassIconButton(
                                icon: Icons.grid_view_rounded,
                                label: 'Guide',
                                size: 40,
                                onTap: _openGuide,
                              ),
                            ),
                          ],
                        ]),
                      ),
                    ),
                  ),
                // Bottom: EPG / seek, transport, volume, fullscreen.
                if (!_guideOpen) _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, 50, phone ? 12 : 24, 18 + MediaQuery.paddingOf(context).bottom),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (_item.live && _epg != null) _EpgStrip(future: _epg!),
                        if (!_item.live) SeekBar(position: _position, duration: _duration, onSeek: _player.seek),
                        const SizedBox(height: 6),
                        Row(children: [
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Previous channel (↑)', onPressed: () => _zap(-1), icon: const Icon(Icons.skip_previous_rounded)),
                          // with a D-pad, the controls start here when they come up
                          DpadStart(
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _playingN,
                              builder: (context, playing, _) => IconButton(
                                tooltip: playing ? 'Pause' : 'Play',
                                iconSize: 34,
                                onPressed: _toggle,
                                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              ),
                            ),
                          ),
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Next channel (↓)', onPressed: () => _zap(1), icon: const Icon(Icons.skip_next_rounded)),
                          const SizedBox(width: 8),
                          // (on a TV the remote sets the volume)
                          if (playersHaveVolume)
                          IconButton(
                            tooltip: 'Mute (M)',
                            onPressed: _mute,
                            icon: Icon(
                              _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              color: volumeBoosted(_volume) ? VyseColors.accent : null, // (boosted)
                            ),
                          ),
                          if (!phone && playersHaveVolume)
                            SizedBox(
                              width: 120,
                              child: SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 3,
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white.withValues(alpha: .2),
                                  thumbColor: Colors.white,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                ),
                                // a mouse's slider; a D-pad passes it over (Mute is beside it)
                                child: ExcludeFocus(
                                  excluding: InputModeTracker.isKeyboardMode(context),
                                  child: VolumeSlider(volume: _volume, max: volumeTopOf(_player), onChanged: _setVolume),
                                ),
                              ),
                            ),
                          const Spacer(),
                          PictureShapeButton(shape: _shape, onTap: _nextShape),
                          const SizedBox(width: 8),
                          if (isDesktopNative)
                            IconButton(
                              tooltip: 'Full screen (F)',
                              onPressed: _toggleFullscreen,
                              icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                            ),
                        ]),
                      ]),
                    ),
                  ),
                ),
                // Channel list for zapping.
                if (!_guideOpen) AnimatedPositioned(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  top: top + 70,
                  bottom: 110,
                  right: _list ? 16 : -360,
                  width: phone ? 280 : 340,
                  // shut to focus while it is off screen; a region while it is open
                  child: ExcludeFocus(excluding: !_list, child: DpadRegion(node: _listRegion, child: _channelList())),
                ),
                if (isDesktopNative && !_fullscreen)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fade(Widget child) => IgnorePointer(
        ignoring: !_chrome,
        // hidden controls are shut to focus as well as to the pointer
        child: ExcludeFocus(
          excluding: !_chrome,
          child: AnimatedOpacity(opacity: _chrome ? 1 : 0, duration: Duration(milliseconds: _chrome ? 110 : 280), child: RepaintBoundary(child: child)),
        ),
      );

  Widget _errorCard() => Glass(
        radius: 18,
        opacity: .8,
        padding: const EdgeInsets.all(22),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.signal_wifi_connected_no_internet_4_rounded, size: 32, color: VyseColors.alert),
          const SizedBox(height: 10),
          const Text("This stream isn't playing", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          if (_verdict != null) ...[
            Text(_verdict!.headline, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: Text(_verdict!.detail, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: VyseDark.textDim))),
          ] else
            const Text('The source may be offline or busy.', style: TextStyle(fontSize: 12.5, color: VyseDark.textDim)),
          const SizedBox(height: 14),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: () => _open(), child: const Text('Retry')),
            if (widget.items.length > 1) TextButton(onPressed: () => _zap(1), child: const Text('Next channel')),
          ]),
        ]),
      );

  Widget _channelList() => Glass(
        radius: 18,
        opacity: .82,
        child: ListView.builder(
          padding: const EdgeInsets.all(8),
          itemCount: widget.items.length,
          itemBuilder: (context, i) {
            final it = widget.items[i];
            final current = i == _index;
            return Pressable(
              autofocus: current, // with a D-pad the list opens on the channel that is on
              onTap: () {
                _index = i;
                _open();
              },
              builder: (context, hovered, _) => Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: current ? VyseColors.accent.withValues(alpha: .16) : Colors.white.withValues(alpha: hovered ? .07 : 0),
                ),
                child: Row(children: [
                  SizedBox(width: 40, height: 28, child: NetImage(url: it.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 40))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(it.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                          color: current ? VyseColors.accent : VyseDark.text,
                        )),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(5)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 7, color: Colors.white),
          SizedBox(width: 5),
          Text('LIVE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: .6, color: Colors.white)),
        ]),
      );
}

/// Now / next from the EPG, with a progress bar through the current programme.
class _EpgStrip extends StatelessWidget {
  const _EpgStrip({required this.future});
  final Future<List<EpgEntry>> future;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<EpgEntry>>(
        future: future,
        builder: (context, snap) {
          final now = DateTime.now();
          final list = snap.data ?? const <EpgEntry>[];
          final i = list.indexWhere((e) => !e.start.isAfter(now) && e.stop.isAfter(now));
          if (i < 0) return const SizedBox.shrink();
          final cur = list[i];
          final next = i + 1 < list.length ? list[i + 1] : null;
          final span = cur.stop.difference(cur.start).inSeconds;
          final f = span <= 0 ? 0.0 : (now.difference(cur.start).inSeconds / span).clamp(0.0, 1.0);
          String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('NOW  ', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: VyseColors.accent, letterSpacing: .6)),
                Expanded(
                  child: Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                Text('${hm(cur.start)} – ${hm(cur.stop)}', style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: f,
                  minHeight: 3,
                  backgroundColor: Colors.white.withValues(alpha: .15),
                  color: VyseColors.accent,
                ),
              ),
              if (next != null) ...[
                const SizedBox(height: 6),
                Text('Next  ${hm(next.start)}  ${next.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VyseDark.textDim)),
              ],
            ]),
          );
        },
      );
}
