import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/m3u_parser.dart';
import '../../services/iptv/m3u_store.dart';
import 'guide_cache.dart';
import 'live_tv.dart';
import 'xmltv.dart';

/// Puts the guide at [url] in [file], as it is served (gzipped or not).
typedef GuideDownload = Future<void> Function(String url, File file);

/// One guide to read, as handed to the other thread.
class _Job {
  _Job(this.files, this.byId, this.byName, this.slimPath, this.limit, this.now);
  final List<String> files;
  final Map<String, Set<String>> byId;
  final Map<String, Set<String>> byName;
  final String slimPath;
  final int limit;
  final DateTime now;
}

/// Off the interface's thread: reads the downloaded guides and writes the slim copy.
Future<Map<String, List<EpgEntry>>> _read(_Job job) async {
  final out = <String, List<EpgEntry>>{};
  for (final path in job.files) {
    final file = File(path);
    final head = await file.openRead(0, 2).fold<List<int>>([], (a, b) => a..addAll(b));
    Stream<List<int>> bytes = file.openRead();
    if (head.length == 2 && head[0] == 0x1f && head[1] == 0x8b) bytes = bytes.transform(gzip.decoder);
    final guide = await readXmltv(
      bytes.transform(const Utf8Decoder(allowMalformed: true)),
      wanted: XmltvWanted(byId: job.byId, byName: job.byName),
      from: job.now,
      to: job.now.add(PlaylistGuide.ahead),
    );
    // (where two guides know a channel, the first named wins)
    for (final e in guide.entries) {
      out.putIfAbsent(e.key, () => e.value);
    }
  }
  if (out.isNotEmpty) await GuideCache.replace(job.slimPath, GuideCache.encode(out, job.now, job.limit));
  return out;
}

class _State {
  final guide = ValueNotifier<Map<String, List<EpgEntry>>>(const {});
  String? url;
  bool restored = false;
  DateTime? fetchedAt;
  Future<void>? loading;
}

/// The XMLTV guide of each M3U playlist. [load] shows the slim copy kept from last time (the next
/// day, this playlist's channels, no descriptions) as soon as it is read, then downloads the
/// guide, reads it off the interface's thread and swaps the full one in.
class PlaylistGuide {
  PlaylistGuide({
    Future<Directory> Function()? folder,
    Future<Directory> Function()? temporary,
    GuideDownload? download,
    Future<String> Function(String url)? fetchPlaylist,
    Future<void> Function(String playlistId, String epgUrl)? onFoundUrl,
  })  : _folder = folder ?? getApplicationSupportDirectory,
        _temporary = temporary ?? getTemporaryDirectory,
        _download = download ?? _httpDownload,
        _fetchPlaylist = fetchPlaylist ?? M3uFetcher.fetch,
        _onFoundUrl = onFoundUrl;

  final Future<Directory> Function() _folder;
  final Future<Directory> Function() _temporary;
  final GuideDownload _download;
  final Future<String> Function(String url) _fetchPlaylist;
  final Future<void> Function(String playlistId, String epgUrl)? _onFoundUrl;

  /// How far ahead the full guide goes (a TV has little memory).
  static const ahead = Duration(hours: 48);

  /// A guide older than this is downloaded again when its playlist is opened.
  static const refreshAfter = Duration(hours: 3);
  static const _retryAfter = Duration(minutes: 5);

  /// Channels the slim copy holds at most.
  static const limit = 4000;

  final _states = <String, _State>{};

  /// A channel's key in [of]: its tvg-id, else its name.
  static String keyOf(M3uChannel c) =>
      c.tvgId.isNotEmpty ? c.tvgId.toLowerCase() : 'n:${(c.tvgName.isNotEmpty ? c.tvgName : c.name).toLowerCase()}';

  _State _state(M3uPlaylist p) => _states.putIfAbsent(p.id, _State.new);

  /// A playlist's programmes by [keyOf]; empty until there is something.
  ValueListenable<Map<String, List<EpgEntry>>> of(M3uPlaylist p) => _state(p).guide;

  /// One channel's programmes, loading the playlist's guide if need be.
  Future<List<EpgEntry>> epgFor(M3uPlaylist p, M3uChannel c) async {
    final s = _state(p);
    if (s.guide.value.isEmpty) await load(p);
    return s.guide.value[keyOf(c)] ?? const [];
  }

  /// The kept copy, then a fresh guide. Never throws: a failure leaves what is shown.
  Future<void> load(M3uPlaylist p) {
    final s = _state(p);
    return s.loading ??= _load(p, s).catchError((Object e) {
      debugPrint('PlaylistGuide: ${e.runtimeType}'); // (never the address: it can hold a key)
    }).whenComplete(() => s.loading = null);
  }

  Future<void> _load(M3uPlaylist p, _State s) async {
    var url = s.url ?? p.epgUrl;
    if (url == null) {
      final source = p.sourceUrl;
      if (source == null) return;
      url = M3uParser.epgUrl(await _fetchPlaylist(source));
      await _onFoundUrl?.call(p.id, url);
    }
    s.url = url;
    if (url.isEmpty) return;

    final name = 'xmltv_${sha1.convert(utf8.encode('${p.id}|$url'))}.json';
    final cache = GuideCache(folder: _folder, fileName: name, limit: limit);
    if (!s.restored) {
      final kept = await cache.read();
      s.restored = true;
      if (kept.isNotEmpty && s.guide.value.isEmpty) s.guide.value = kept;
    }

    final at = s.fetchedAt;
    final now = DateTime.now();
    if (at != null && now.difference(at) < refreshAfter) return;
    // (a failure is tried again after [_retryAfter], not on every visit)
    s.fetchedAt = now.subtract(refreshAfter - _retryAfter);

    final byId = <String, Set<String>>{};
    final byName = <String, Set<String>>{};
    for (final c in p.channels) {
      final key = keyOf(c);
      if (c.tvgId.isNotEmpty) (byId[c.tvgId.toLowerCase()] ??= {}).add(key);
      for (final n in {c.tvgName, c.name}) {
        if (n.isNotEmpty) (byName[n.toLowerCase()] ??= {}).add(key);
      }
    }

    final temp = await _temporary();
    final files = <File>[];
    try {
      for (final (i, one) in url.split(',').map((u) => u.trim()).where((u) => u.isNotEmpty).indexed) {
        final file = File('${temp.path}${Platform.pathSeparator}$name.$i.download');
        files.add(file);
        await _download(one, file);
      }
      final fresh = await compute(_read, _Job([for (final f in files) f.path], byId, byName, await cache.path(), limit, now));
      if (fresh.isNotEmpty) {
        s.guide.value = fresh;
        s.fetchedAt = now;
      }
    } finally {
      for (final f in files) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  static Future<void> _httpDownload(String url, File file) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url))..headers['User-Agent'] = 'VLC/3.0.20 LibVLC/3.0.20';
      final response = await client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      await file.parent.create(recursive: true);
      final sink = file.openWrite();
      try {
        var size = 0;
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          size += chunk.length;
          if (size > 150 * 1024 * 1024) throw const HttpException('guide too large');
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }
  }
}

PlaylistGuide _playlistGuide = PlaylistGuide(onFoundUrl: (id, url) => iptv.setM3uEpgUrl(id, url));

/// One for the whole app run.
PlaylistGuide get playlistGuide => _playlistGuide;

@visibleForTesting
set playlistGuide(PlaylistGuide value) => _playlistGuide = value;
