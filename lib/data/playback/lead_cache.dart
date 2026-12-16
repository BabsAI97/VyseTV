// VyseTV addition (not in upstream).
//
// "Buffer first" and next-episode preload, for a player that fetches the video itself and cannot
// be told how much to hold ahead: the LG webOS player (platform/player_webos.dart) reads from a
// relay on this device (support/header_relay.dart), so what the relay already has on the TV's
// storage is handed over at the speed of the device, not of the link.
//
// A fill downloads the first [want] bytes of one link to a file, one connection, in order. The
// relay answers a request for those bytes from the file and carries on from the link for the
// rest ([LeadCache.cover]). It never touches a link that is not asked for: a provider that
// allows one connection only is left alone by the callers (live channels never come here).
//
// The file lives in the system's temporary folder and goes when the fill is dropped, when the
// next one starts ([LeadCache.keepOnly]) or when the app starts ([LeadCache.sweep]).

import 'dart:async';
import 'dart:io';

/// How far a fill has got.
class LeadProgress {
  const LeadProgress(this.have, this.want);
  final int have;
  final int want;

  /// 0 to 1.
  double get fraction => want <= 0 ? 1 : (have / want).clamp(0.0, 1.0).toDouble();
  bool get full => have >= want;
}

class LeadFill {
  LeadFill._(this.url, this.headers, this.want, this.file);

  final String url;
  final Map<String, String> headers;

  /// The bytes asked for (the file's own length if that is less).
  int want;
  final File file;

  /// Bytes on disk, from the start of the file.
  int have = 0;

  /// The whole file's length at the link, once it has said.
  int? total;

  /// The link's own content type, said again when the file answers for it.
  String contentType = 'video/mp4';

  /// Why it stopped short, if it did.
  String? failed;

  /// True once it has stopped: full, the end of the file, a failure or [cancel].
  bool finished = false;

  bool _cancelled = false;
  HttpClientRequest? _request;
  final _progress = StreamController<LeadProgress>.broadcast();

  Stream<LeadProgress> get progress => _progress.stream;
  LeadProgress get now => LeadProgress(have, want);

  /// Enough is there to start: the target, or all there is.
  bool get ready => have >= want || (finished && failed == null);

  void cancel() {
    _cancelled = true;
    _request?.abort();
  }

  Future<void> _run(HttpClient client) async {
    RandomAccessFile? out;
    try {
      final rq = await client.getUrl(Uri.parse(url));
      _request = rq;
      headers.forEach(rq.headers.set);
      rq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${want - 1}');
      final res = await rq.close();
      if (res.statusCode != 206 && res.statusCode != 200) {
        failed = 'HTTP ${res.statusCode}';
        await res.drain<void>().catchError((Object _) {});
        return;
      }
      contentType = res.headers.value(HttpHeaders.contentTypeHeader) ?? contentType;
      final m = RegExp(r'/(\d+)\s*$').firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
      total = m != null ? int.tryParse(m.group(1)!) : (res.statusCode == 200 && res.contentLength >= 0 ? res.contentLength : null);
      final t = total;
      if (t != null && t < want) want = t;
      out = await file.open(mode: FileMode.write);
      await for (final chunk in res) {
        if (_cancelled) break;
        var piece = chunk;
        if (have + piece.length > want) piece = piece.sublist(0, want - have);
        await out.writeFrom(piece);
        have += piece.length;
        if (!_progress.isClosed) _progress.add(now);
        if (have >= want) break;
      }
      // (the link ended before the target: what there is, is the whole file)
      if (have < want && !_cancelled) {
        total ??= have;
        want = have;
      }
    } catch (e) {
      if (!_cancelled) failed = e.runtimeType.toString();
    } finally {
      finished = true;
      try {
        await out?.close();
      } catch (_) {}
      _request = null;
      if (!_progress.isClosed) {
        _progress.add(now);
        unawaited(_progress.close());
      }
    }
  }
}

class LeadCache {
  LeadCache._();
  static final instance = LeadCache._();

  /// The most a fill may take: a TV's storage is not a disk.
  static const maxBytes = 2 * 1024 * 1024 * 1024;

  /// What a minute of a 4K file is taken to be (about 40 Mbit/s), in bytes. The link says how
  /// big a file is, not how long it plays, so a number of minutes is only this much.
  static const bytesPerMinute = 5 * 1000 * 1000 * 60;

  /// Where fills are kept; tests give their own.
  Directory? dir;

  final _client = HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 15);
  final _fills = <String, LeadFill>{};
  var _n = 0;

  /// The size to ask for [minutes] ahead.
  static int bytesFor(int minutes) => (minutes * bytesPerMinute).clamp(0, maxBytes).toInt();

  // (the relay holds a link as a parsed Uri, which can spell it differently: the same key for both)
  static String _key(String url) => Uri.tryParse(url)?.toString() ?? url;

  LeadFill? forUrl(String url) => _fills[_key(url)];

  /// Begins filling [url] (or returns the fill it already has). Null when there is nothing to
  /// fill or no place to keep it.
  Future<LeadFill?> start(String url, Map<String, String>? headers, {required int bytes}) async {
    final uri = Uri.tryParse(url);
    if (bytes <= 0 || uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) return null;
    if (uri.host == '127.0.0.1' || uri.host == 'localhost') return null; // already on this device
    final key = _key(url);
    final have = _fills[key];
    if (have != null && have.failed == null && !have._cancelled) return have;
    try {
      final d = dir ??= await Directory.systemTemp.createTemp('vyse_lead_');
      final fill = LeadFill._(url, Map.of(headers ?? const {}), bytes.clamp(1, maxBytes).toInt(), File('${d.path}/${++_n}.part'));
      _fills[key] = fill;
      unawaited(fill._run(_client));
      return fill;
    } catch (_) {
      return null;
    }
  }

  /// Lets go of everything but [url] (a film is playing; the one before it is over).
  Future<void> keepOnly(String? url) async {
    for (final k in _fills.keys.toList()) {
      if (url == null || k != _key(url)) await drop(k);
    }
  }

  Future<void> drop(String url) async {
    final f = _fills.remove(_key(url));
    if (f == null) return;
    f.cancel();
    try {
      if (f.file.existsSync()) await f.file.delete();
    } catch (_) {}
  }

  /// Deletes what an earlier run left behind.
  Future<void> sweep() async {
    try {
      for (final e in Directory.systemTemp.listSync()) {
        if (e is Directory && e.path.split('/').last.startsWith('vyse_lead_') && e.path != dir?.path) {
          await e.delete(recursive: true);
        }
      }
    } catch (_) {}
  }

  /// Answers [req] for [url] from the file where it can, and from [rest] for what it cannot:
  /// the bytes from `from` on (null to ask for a plain, whole answer). Returns false when the
  /// fill cannot help (not asked for, the request starts past what is on disk, no known
  /// length): the caller passes the request on as it was.
  Future<bool> cover(HttpRequest req, LeadFill fill, Future<HttpClientResponse> Function(int from, int? to) rest) async {
    final total = fill.total;
    if (total == null || fill.have <= 0 || req.method != 'GET') return false;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(req.headers.value(HttpHeaders.rangeHeader)?.trim() ?? '');
    final ranged = m != null;
    var a = ranged && m.group(1)!.isNotEmpty ? int.parse(m.group(1)!) : 0;
    var b = ranged && m.group(2)!.isNotEmpty ? int.parse(m.group(2)!) : total - 1;
    // (a suffix range, "the last N bytes", is the player's own business: passed on)
    if (ranged && m.group(1)!.isEmpty) return false;
    if (b >= total) b = total - 1;
    final have = fill.have; // a snapshot: the fill goes on growing
    if (a >= have || a > b) return false;
    final res = req.response;
    res.statusCode = ranged ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentTypeHeader, fill.contentType);
    if (ranged) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $a-$b/$total');
    res.contentLength = b - a + 1;
    final end = b < have - 1 ? b : have - 1;
    final raf = await fill.file.open();
    try {
      await raf.setPosition(a);
      var left = end - a + 1;
      while (left > 0) {
        final part = await raf.read(left < 262144 ? left : 262144);
        if (part.isEmpty) break;
        res.add(part);
        left -= part.length;
        await res.flush();
      }
    } finally {
      await raf.close();
    }
    if (b > end) {
      final up = await rest(end + 1, b);
      await res.addStream(up);
    }
    await res.close();
    return true;
  }
}
