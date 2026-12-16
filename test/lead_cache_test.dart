import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/lead_cache.dart';

/// A range-capable server on this machine serving [body] (or a status, for the failure case).
Future<HttpServer> _serve(Uint8List body, {int? status}) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((req) async {
    if (status != null) {
      req.response.statusCode = status;
      await req.response.close();
      return;
    }
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
    var a = 0, b = body.length - 1;
    if (m != null) {
      if (m.group(1)!.isNotEmpty) a = int.parse(m.group(1)!);
      if (m.group(2)!.isNotEmpty) b = int.parse(m.group(2)!);
      if (b >= body.length) b = body.length - 1;
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $a-$b/${body.length}');
    }
    req.response.headers.contentType = ContentType('video', 'mp4');
    req.response.contentLength = b - a + 1;
    req.response.add(body.sublist(a, b + 1));
    await req.response.close();
  });
  return s;
}

Future<void> _until(bool Function() ok) async {
  final t = Stopwatch()..start();
  while (!ok()) {
    if (t.elapsed > const Duration(seconds: 10)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory tmp;
  late Uint8List body;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vyse_lead_test_');
    LeadCache.instance.dir = tmp;
    body = Uint8List.fromList(List.generate(100000, (i) => i % 251));
  });

  tearDown(() async {
    await LeadCache.instance.keepOnly(null);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('bytesFor is minutes of 4K, capped', () {
    expect(LeadCache.bytesFor(0), 0);
    expect(LeadCache.bytesFor(1), LeadCache.bytesPerMinute);
    expect(LeadCache.bytesFor(100000), LeadCache.maxBytes);
  });

  test('a fill reaches its target and keeps the first bytes', () async {
    final s = await _serve(body);
    final url = 'http://127.0.0.1:${s.port}/a.mp4';
    final fill = await LeadCache.instance.start(url, null, bytes: 40000);
    expect(fill, isNotNull);
    await _until(() => fill!.finished);
    expect(fill!.failed, isNull);
    expect(fill.ready, isTrue);
    expect(fill.have, 40000);
    expect(fill.total, body.length);
    expect(fill.file.readAsBytesSync(), body.sublist(0, 40000));
    await s.close(force: true);
  });

  test('a file shorter than the target is the whole file', () async {
    final s = await _serve(body);
    final fill = await LeadCache.instance.start('http://127.0.0.1:${s.port}/a.mp4', null, bytes: 500000);
    await _until(() => fill!.finished);
    expect(fill!.ready, isTrue);
    expect(fill.have, body.length);
    expect(fill.want, body.length);
    await s.close(force: true);
  });

  test('an error answer is a failure, not a ready fill', () async {
    final s = await _serve(body, status: 403);
    final fill = await LeadCache.instance.start('http://127.0.0.1:${s.port}/a.mp4', null, bytes: 1000);
    await _until(() => fill!.finished);
    expect(fill!.failed, 'HTTP 403');
    expect(fill.ready, isFalse);
    await s.close(force: true);
  });

  test('nothing to fill for this device or a non-web link', () async {
    expect(await LeadCache.instance.start('http://127.0.0.1:9/x', null, bytes: 10), isNull);
    expect(await LeadCache.instance.start('file:///x', null, bytes: 10), isNull);
    expect(await LeadCache.instance.start('http://example.com/x', null, bytes: 0), isNull);
  });

  test('cover answers from the file and carries on from the link', () async {
    final s = await _serve(body);
    final url = 'http://127.0.0.1:${s.port}/a.mp4';
    final fill = (await LeadCache.instance.start(url, null, bytes: 30000))!;
    await _until(() => fill.finished);

    // a relay in front of the same server, using cover()
    final relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    relay.listen((req) async {
      final done = await LeadCache.instance.cover(req, fill, (from, to) async {
        final rq = await client.getUrl(Uri.parse(url));
        rq.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-${to ?? ''}');
        return rq.close();
      });
      if (!done) {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });

    Future<(int, List<int>)> get(String range) async {
      final c = HttpClient();
      final rq = await c.getUrl(Uri.parse('http://127.0.0.1:${relay.port}/'));
      rq.headers.set(HttpHeaders.rangeHeader, range);
      final res = await rq.close();
      final out = <int>[];
      await for (final x in res) {
        out.addAll(x);
      }
      c.close();
      return (res.statusCode, out);
    }

    // wholly inside the file
    var r = await get('bytes=100-199');
    expect(r.$1, 206);
    expect(r.$2, body.sublist(100, 200));
    // across the end of the file: cached part then the link, joined without a gap
    r = await get('bytes=29000-31999');
    expect(r.$1, 206);
    expect(r.$2, body.sublist(29000, 32000));
    // from the start to the end of everything
    r = await get('bytes=0-');
    expect(r.$2.length, body.length);
    expect(r.$2, body);
    // past what is on disk: passed on (this relay says 404)
    r = await get('bytes=50000-50100');
    expect(r.$1, 404);

    client.close(force: true);
    await relay.close(force: true);
    await s.close(force: true);
  });
}
