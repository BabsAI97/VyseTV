// A playlist's XMLTV guide: found in the playlist's header, read for its channels only, kept
// slim on the device and shown at once on the next run while the full one is downloaded.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/live_tv/playlist_guide.dart';
import 'package:vyse_tv/data/live_tv/xmltv.dart';
import 'package:vyse_tv/models/iptv/m3u_models.dart';
import 'package:vyse_tv/services/iptv/m3u_parser.dart';

String stamp(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year}${two(u.month)}${two(u.day)}${two(u.hour)}${two(u.minute)}${two(u.second)} +0000';
}

String programme(String channel, String title, int from, int to, {String desc = 'About it'}) {
  final now = DateTime.now();
  return '<programme start="${stamp(now.add(Duration(hours: from)))}" stop="${stamp(now.add(Duration(hours: to)))}" channel="$channel">'
      '<title lang="en">$title</title><desc>$desc</desc><icon src="http://img.example/x.png"/></programme>\n';
}

String guide() => '<?xml version="1.0" encoding="UTF-8"?>\n<tv>\n'
    '<channel id="One.uk"><display-name>Channel One</display-name></channel>\n'
    '<channel id="x2"><display-name>Channel Two</display-name><icon src="a"/></channel>\n'
    '<channel id="empty"/>\n'
    '${programme('One.uk', 'Aired', -3, -2)}'
    '${programme('One.uk', 'News &amp; weather', -1, 1)}'
    '${programme('One.uk', '<![CDATA[Film <Night>]]>', 1, 3)}'
    '${programme('One.uk', 'Day after tomorrow', 30, 31)}'
    '${programme('x2', 'Found by name', -1, 1)}'
    '${programme('Other.uk', 'Nobody asked', -1, 1)}'
    '</tv>\n';

const playlist = M3uPlaylist(
  id: 'pl1',
  name: 'Mine',
  sourceUrl: 'http://lists.example/me.m3u',
  addedAt: 0,
  updatedAt: 0,
  epgUrl: 'http://guide.example/secret-key/guide.xml.gz',
  channels: [
    M3uChannel(name: 'One HD', url: 'http://s.example/1', tvgId: 'one.uk'),
    M3uChannel(name: 'Channel Two', url: 'http://s.example/2'),
  ],
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('xmltv'));
  tearDown(() => dir.deleteSync(recursive: true));

  PlaylistGuide store(GuideDownload download, {void Function(String, String)? found, String header = ''}) => PlaylistGuide(
        folder: () async => dir,
        temporary: () async => dir,
        download: download,
        fetchPlaylist: (_) async => header,
        onFoundUrl: (id, url) async => found?.call(id, url),
      );

  Future<void> gzipped(String url, File file) => file.writeAsBytes(gzip.encode(utf8.encode(guide())));

  test('the header names the guide', () {
    expect(M3uParser.epgUrl('#EXTM3U url-tvg="http://g.example/a.xml.gz"\n#EXTINF:-1,X\nhttp://x'), 'http://g.example/a.xml.gz');
    expect(M3uParser.epgUrl('﻿#EXTM3U x-tvg-url="http://g.example/b.xml,http://g.example/c.xml"\r\n'), 'http://g.example/b.xml,http://g.example/c.xml');
    expect(M3uParser.epgUrl('#EXTM3U\n'), '');
    const kept = M3uPlaylist(id: 'a', name: 'b', sourceUrl: null, addedAt: 0, updatedAt: 0, channels: [], epgUrl: 'u');
    expect(M3uPlaylist.fromJson(kept.toJson()).epgUrl, 'u');
  });

  test('the reader keeps the wanted channels, in any size of piece', () async {
    final text = guide();
    for (final size in [7, 64, text.length]) {
      final pieces = [for (var i = 0; i < text.length; i += size) text.substring(i, i + size > text.length ? text.length : i + size)];
      final out = await readXmltv(
        Stream.fromIterable(pieces),
        wanted: const XmltvWanted(byId: {'one.uk': {'one'}}, byName: {'channel two': {'two'}}),
        from: DateTime.now(),
        to: DateTime.now().add(const Duration(hours: 24)),
      );
      expect(out.keys.toSet(), {'one', 'two'}, reason: 'pieces of $size');
      expect(out['one']!.map((e) => e.title), ['News & weather', 'Film <Night>'], reason: 'pieces of $size');
      expect(out['two']!.single.title, 'Found by name');
    }
  });

  test('times carry their offset', () {
    expect(xmltvTime('20261203213000 +0100')!.toUtc(), DateTime.utc(2026, 12, 3, 20, 30));
    expect(xmltvTime('202612032130 -0230')!.toUtc(), DateTime.utc(2026, 12, 4, 0, 0));
    expect(xmltvTime('rubbish'), isNull);
  });

  test('the next run shows the slim copy at once, then the full guide', () async {
    final first = store(gzipped);
    await first.load(playlist);
    final full = first.of(playlist).value;
    expect(full['one.uk']!.first.title, 'News & weather');
    expect(full['one.uk']!.first.description, 'About it');
    expect(full['one.uk'], hasLength(3), reason: 'the full guide goes two days ahead');
    expect(full['n:channel two']!.single.title, 'Found by name');

    final files = dir.listSync().map((f) => f.path.split(Platform.pathSeparator).last).toList();
    expect(files, hasLength(1), reason: 'the download is gone');
    final slim = File('${dir.path}${Platform.pathSeparator}${files.single}').readAsStringSync();
    for (final absent in ['About it', 'Day after tomorrow', 'Nobody asked', 'img.example', 'secret-key']) {
      expect(slim, isNot(contains(absent)));
    }

    final hold = Completer<void>();
    final second = store((url, file) async {
      await hold.future;
      await file.writeAsString(guide()); // not gzipped is read too
    });
    final loading = second.load(playlist);
    for (var i = 0; i < 400 && second.of(playlist).value.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(second.of(playlist).value['one.uk']!.map((e) => e.title), ['News & weather', 'Film <Night>']);
    expect(second.of(playlist).value['one.uk']!.first.description, isEmpty);
    hold.complete();
    await loading;
    expect(second.of(playlist).value['one.uk']!.first.description, 'About it');
  });

  test('a failed download leaves the kept guide, and a playlist added before finds its own', () async {
    await store(gzipped).load(playlist);
    final offline = store((url, file) async => throw const SocketException('offline'));
    await offline.load(playlist);
    expect(offline.of(playlist).value['one.uk'], isNotEmpty);

    final found = <String>[];
    final asked = <String>[];
    const old = M3uPlaylist(id: 'old', name: 'Old', sourceUrl: 'http://lists.example/old.m3u', addedAt: 0, updatedAt: 0, channels: [M3uChannel(name: 'One', url: 'u', tvgId: 'One.uk')]);
    final later = store(
      (url, file) async {
        asked.add(url);
        await gzipped(url, file);
      },
      header: '#EXTM3U url-tvg="http://guide.example/old.xml.gz"\n',
      found: (id, url) => found.add('$id $url'),
    );
    expect((await later.epgFor(old, old.channels.single)).first.title, 'News & weather');
    expect(asked, ['http://guide.example/old.xml.gz']);
    expect(found, ['old http://guide.example/old.xml.gz']);
  });
}
