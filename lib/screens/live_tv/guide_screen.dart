import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/live_tv/live_guide.dart';
import '../../data/live_tv/live_tv.dart';
import '../../dpad/dpad_navigator.dart';
import '../../dpad/key_event_utils.dart';
import '../../models/iptv/iptv_models.dart';
import '../../widgets/section_chrome.dart';

/// Full-screen guide: one row per channel, time running left to right.
///
/// Rabbit Ears never had this screen. Its guide is the now/next line under a
/// channel and the short list in a channel's details. This is that data drawn
/// as a grid. Programmes come from [LiveItem.epg], the same callback the player
/// strip uses: playlistGuide.epgFor for an M3U channel (about a day of XMLTV)
/// and iptv.epgFor for a portal channel (the short now/next list). [liveGuide]
/// supplies the clock, the same one those rows already tick.
///
/// Opened on the remote's Guide key. OK tunes the highlighted channel (the
/// route pops with its index). Back, or Guide again, closes it.
Future<int?> openTvGuide(BuildContext context, {required List<LiveItem> items, required int index}) {
  return Navigator.of(context, rootNavigator: true).push<int>(PageRouteBuilder(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) => TvGuidePage(items: items, index: index),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

class TvGuidePage extends StatefulWidget {
  const TvGuidePage({super.key, required this.items, required this.index});

  final List<LiveItem> items;
  final int index;

  @override
  State<TvGuidePage> createState() => _TvGuidePageState();
}

class _GuideRow {
  bool started = false;
  List<EpgEntry>? programmes;
}

class _TvGuidePageState extends State<TvGuidePage> {
  static const _rowH = 64.0;
  static const _slotW = 168.0;
  static const _slotMin = 30;
  static const _atOnce = 3;

  final _scroll = ScrollController();
  late final List<_GuideRow> _rows = List.generate(widget.items.length, (_) => _GuideRow());
  late int _channel = widget.items.isEmpty ? 0 : widget.index.clamp(0, widget.items.length - 1).toInt();
  late DateTime _focusAt = DateTime.now();
  late DateTime _origin = _snap(_focusAt.subtract(const Duration(minutes: _slotMin)));
  final _pending = <int>[];
  int _inflight = 0;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    liveGuide.addWatcher();
    liveGuide.clock.addListener(_tick);
    if (widget.items.isNotEmpty) _askAround(_channel);
    _reveal();
  }

  @override
  void dispose() {
    _gen++;
    liveGuide.clock.removeListener(_tick);
    liveGuide.removeWatcher();
    _scroll.dispose();
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  DateTime _snap(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % _slotMin);

  DateTime _clampOrigin(DateTime t) {
    final min = _snap(DateTime.now().subtract(const Duration(hours: 1)));
    final max = _snap(DateTime.now().add(const Duration(hours: 20)));
    if (t.isBefore(min)) return min;
    if (t.isAfter(max)) return max;
    return t;
  }

  double _col(BuildContext context) => Layout.isPhone(context) ? 128 : 196;

  int _slotsFor(BuildContext context) {
    final room = MediaQuery.sizeOf(context).width - _col(context) - 32;
    return math.max(3, (room / _slotW).floor());
  }

  void _askAround(int index) {
    final n = widget.items.length;
    final from = math.max(0, index - 3);
    final to = math.min(n, index + 12);
    for (var i = from; i < to; i++) {
      _enqueue(i);
    }
  }

  void _enqueue(int i) {
    if (i < 0 || i >= _rows.length) return;
    final row = _rows[i];
    if (row.started) return;
    final ask = widget.items[i].epg;
    if (ask == null) {
      row.started = true;
      row.programmes = const [];
      return;
    }
    if (_inflight >= _atOnce) {
      if (!_pending.contains(i)) _pending.add(i);
      return;
    }
    row.started = true;
    _inflight++;
    unawaited(_load(i, ask, _gen));
  }

  Future<void> _load(int i, Future<List<EpgEntry>> Function() ask, int gen) async {
    var list = const <EpgEntry>[];
    try {
      list = await ask();
    } catch (_) {
      list = const [];
    } finally {
      _inflight--;
    }
    if (!mounted || gen != _gen) return;
    final sorted = [...list]..sort((a, b) => a.start.compareTo(b.start));
    setState(() {
      _rows[i].programmes = sorted;
      if (i == _channel) {
        final e = _covering(sorted, _focusAt);
        if (e != null) _place(e);
      }
    });
    _pump();
  }

  void _pump() {
    if (!mounted || _pending.isEmpty || _inflight >= _atOnce) return;
    _enqueue(_pending.removeAt(0));
  }

  EpgEntry? _covering(List<EpgEntry> list, DateTime t) {
    EpgEntry? nearest;
    var best = const Duration(days: 365);
    for (final e in list) {
      if (!e.start.isAfter(t) && e.stop.isAfter(t)) return e;
      final d = e.start.difference(t).abs();
      if (d < best) {
        nearest = e;
        best = d;
      }
    }
    return nearest;
  }

  EpgEntry? _focused() {
    if (widget.items.isEmpty) return null;
    final list = _rows[_channel].programmes;
    if (list == null || list.isEmpty) return null;
    return _covering(list, _focusAt);
  }

  /// Keeps [e] inside the window. Called from setState, so it only moves fields.
  void _place(EpgEntry e) {
    final slots = _slotsFor(context);
    final end = _origin.add(Duration(minutes: _slotMin * slots));
    if (e.start.isBefore(_origin)) {
      _origin = _clampOrigin(_snap(e.start));
    } else if (!e.start.add(const Duration(minutes: _slotMin)).isBefore(end)) {
      _origin = _clampOrigin(_snap(e.start).subtract(Duration(minutes: _slotMin * math.max(1, slots - 2))));
    }
  }

  void _moveChannel(int dir) {
    if (widget.items.isEmpty) return;
    final next = (_channel + dir).clamp(0, widget.items.length - 1).toInt();
    if (next == _channel) return;
    setState(() => _channel = next);
    _askAround(next);
    _reveal();
  }

  void _stepProgramme(int dir) {
    final list = widget.items.isEmpty ? null : _rows[_channel].programmes;
    if (list == null || list.isEmpty) {
      _pan(dir);
      return;
    }
    final cur = _covering(list, _focusAt);
    final i = cur == null ? (dir < 0 ? 0 : list.length - 1) : list.indexOf(cur);
    final n = i + dir;
    if (cur == null || n < 0 || n >= list.length) {
      _pan(dir);
      return;
    }
    setState(() {
      _focusAt = list[n].start.add(const Duration(seconds: 1));
      _place(list[n]);
    });
  }

  void _pan(int dir) {
    final next = _clampOrigin(_origin.add(Duration(minutes: _slotMin * dir)));
    if (next == _origin) return;
    setState(() {
      _origin = next;
      _focusAt = _focusAt.add(Duration(minutes: _slotMin * dir));
    });
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || widget.items.isEmpty) return;
      final target = _channel * _rowH;
      final pos = _scroll.position;
      final view = pos.viewportDimension;
      if (view <= 0) return;
      final top = pos.pixels;
      final next = target < top ? target : (target + _rowH > top + view ? target + _rowH - view : null);
      if (next != null) _scroll.jumpTo(next.clamp(0.0, pos.maxScrollExtent));
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (ModalRoute.of(context)?.isCurrent != true) return KeyEventResult.ignored;
    if (event.logicalKey.isBackKey) return handleBackKeyNavigation(context, event);
    final guideKey = event.logicalKey == LogicalKeyboardKey.guide || event.physicalKey == PhysicalKeyboardKey.programGuide;
    if (guideKey) {
      if (event is KeyDownEvent) Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.channelUp) {
      _moveChannel(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.channelDown) {
      _moveChannel(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _stepProgramme(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _stepProgramme(1);
      return KeyEventResult.handled;
    }
    if (key.isSelectKey) {
      if (event is KeyDownEvent && widget.items.isNotEmpty) Navigator.of(context).pop(_channel);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final col = _col(context);
    final slots = _slotsFor(context);
    final top = Layout.windowChrome(context);
    final focused = _focused();
    return Scaffold(
      backgroundColor: VyseColors.bg,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, top + 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(now),
            const SizedBox(height: 10),
            _ruler(col, slots),
            const SizedBox(height: 4),
            Expanded(child: _body(col, slots, now, focused)),
            const SizedBox(height: 8),
            _detail(focused, now),
          ]),
        ),
      ),
    );
  }

  Widget _header(DateTime now) => Row(children: [
        GestureDetector(
          onTap: () => Navigator.of(context).maybePop(),
          child: Icon(Icons.arrow_back_rounded, color: VyseColors.text, size: 26),
        ),
        const SizedBox(width: 12),
        Text('Guide', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: VyseColors.text)),
        const Spacer(),
        Text(
          '${fmtDate(now)}   ${guideTime(now)}',
          style: TextStyle(fontSize: 14, color: VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ]);

  Widget _ruler(double col, int slots) {
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]);
    return SizedBox(
      height: 22,
      child: Row(children: [
        SizedBox(width: col),
        Expanded(
          child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
              for (var i = 0; i < slots; i++)
                Positioned(
                  left: i * _slotW,
                  top: 0,
                  child: Text(guideTime(_origin.add(Duration(minutes: _slotMin * i))), style: style),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _body(double col, int slots, DateTime now, EpgEntry? focused) {
    if (widget.items.isEmpty) {
      return Center(child: Text('No channels', style: TextStyle(fontSize: 15, color: VyseColors.textDim)));
    }
    final end = _origin.add(Duration(minutes: _slotMin * slots));
    final nowX = !now.isBefore(_origin) && now.isBefore(end) ? now.difference(_origin).inSeconds / (_slotMin * 60) * _slotW : null;
    return Stack(children: [
      ListView.builder(
        controller: _scroll,
        itemExtent: _rowH,
        itemCount: widget.items.length,
        itemBuilder: (_, i) => _row(i, col, slots, end, focused),
      ),
      if (nowX != null)
        Positioned(
          left: col + nowX,
          top: 0,
          bottom: 0,
          child: IgnorePointer(child: ColoredBox(color: VyseColors.accent, child: const SizedBox(width: 2))),
        ),
    ]);
  }

  Widget _row(int i, double col, int slots, DateTime end, EpgEntry? focused) {
    final item = widget.items[i];
    final row = _rows[i];
    final on = i == _channel;
    final list = row.programmes;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: on ? VyseColors.accent.withValues(alpha: .08) : null,
        border: Border(bottom: BorderSide(color: VyseColors.stroke)),
      ),
      child: Row(children: [
        Container(width: 3, color: on ? VyseColors.accent : Colors.transparent),
        SizedBox(
          width: col - 3,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              SizedBox(
                width: 42,
                height: 28,
                child: NetImage(url: item.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: 84),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: on ? VyseColors.accent : VyseColors.text, height: 1.2),
                ),
              ),
            ]),
          ),
        ),
        Expanded(
          child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
              for (var s = 0; s < slots; s++)
                Positioned(left: s * _slotW, top: 0, bottom: 0, child: ColoredBox(color: VyseColors.stroke, child: const SizedBox(width: 1))),
              if (list == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text('Loading the guide', style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint)),
                  ),
                )
              else if (list.isEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text('No guide', style: TextStyle(fontSize: 12.5, color: VyseColors.textFaint)),
                  ),
                )
              else
                for (final e in list)
                  if (e.stop.isAfter(_origin) && e.start.isBefore(end) && e.stop.isAfter(e.start)) _block(e, identical(e, focused)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _block(EpgEntry e, bool focused) {
    final left = e.start.difference(_origin).inSeconds / (_slotMin * 60) * _slotW;
    final span = e.stop.difference(e.start).inSeconds / (_slotMin * 60) * _slotW - 4;
    final width = span < 8 ? 8.0 : span;
    final now = DateTime.now();
    final onNow = !e.start.isAfter(now) && e.stop.isAfter(now);
    final title = _title(e);
    return Positioned(
      left: left,
      width: width,
      top: 8,
      bottom: 8,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: focused ? VyseColors.accent.withValues(alpha: .28) : (onNow ? VyseColors.accent.withValues(alpha: .14) : VyseColors.surfaceHi),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: focused ? VyseColors.accent : VyseColors.stroke, width: focused ? 2 : 1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              title.isEmpty ? guideTime(e.start) : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: VyseColors.text),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(EpgEntry? entry, DateTime now) {
    final quiet = TextStyle(fontSize: 13, color: VyseColors.textFaint);
    final item = widget.items.isEmpty ? null : widget.items[_channel];
    final loading = item != null && _rows[_channel].programmes == null && item.epg != null;
    return Container(
      constraints: const BoxConstraints(minHeight: 88),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(color: VyseColors.surface, borderRadius: BorderRadius.circular(10)),
      child: entry == null
          ? Align(
              alignment: Alignment.centerLeft,
              child: Text(loading ? 'Loading the guide' : 'No guide for this channel', style: quiet),
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(
                _title(entry).isEmpty ? 'No title' : _title(entry),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: VyseColors.text),
              ),
              const SizedBox(height: 4),
              Text(
                '${guideTime(entry.start)} – ${guideTime(entry.stop)}    ${item?.title ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              if (!entry.start.isAfter(now) && entry.stop.isAfter(now)) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: NowNext(entry, null).progress(now),
                    minHeight: 3,
                    backgroundColor: VyseColors.ink.withValues(alpha: .12),
                    color: VyseColors.accent,
                  ),
                ),
              ],
              if (_blurb(entry).isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(_blurb(entry), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, height: 1.35, color: VyseColors.textDim)),
              ],
            ]),
    );
  }

  String _title(EpgEntry e) {
    final t = e.title.trim();
    return t.isEmpty || looksLikeId(t) ? '' : t;
  }

  String _blurb(EpgEntry e) {
    final t = e.description.trim();
    return t.isEmpty || looksLikeId(t) ? '' : t;
  }
}
