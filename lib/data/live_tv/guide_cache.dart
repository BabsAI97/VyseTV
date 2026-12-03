import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/iptv/iptv_models.dart';

/// A slim copy of the Live TV guide, kept on the device so that rows have something to show at
/// once on the next run, while the portal is asked again behind them. Only what a row needs: the
/// times and titles of the next [ahead] hours, never descriptions. Channels are named by a hash
/// ([keyFor]), because a portal's own key holds its user name and password.
class GuideCache {
  GuideCache({Future<Directory> Function()? folder, this.fileName = 'live_guide.json', this.limit = maxChannels})
      : _folder = folder ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _folder;
  final String fileName;

  /// The channels this file holds at most.
  final int limit;

  static const ahead = Duration(hours: 24);

  /// The channels kept, the most recently answered ones: a TV has little memory.
  static const maxChannels = 800;

  /// Above this, the file is read and written off the interface's thread.
  static const _heavy = 64 * 1024;

  static String keyFor(String channelKey) => sha1.convert(utf8.encode(channelKey)).toString();

  /// What is still worth keeping of [list] at [now]: not yet over, starting within [ahead],
  /// without its descriptions.
  static List<EpgEntry> slim(List<EpgEntry> list, DateTime now) {
    final until = now.add(ahead);
    return [
      for (final e in list)
        if (e.stop.isAfter(now) && e.start.isBefore(until)) EpgEntry(title: e.title, description: '', start: e.start, stop: e.stop),
    ];
  }

  /// Where the file is.
  Future<String> path() async => '${(await _folder()).path}${Platform.pathSeparator}$fileName';

  Future<File> _file() async => File(await path());

  /// What was kept, still current at [now]. Never throws: no file, or a broken one, is no guide.
  Future<Map<String, List<EpgEntry>>> read({DateTime? now}) async {
    try {
      final f = await _file();
      if (!await f.exists()) return {};
      final text = await f.readAsString();
      final message = (text, now ?? DateTime.now());
      return text.length > _heavy ? await compute(_decode, message) : _decode(message);
    } catch (_) {
      return {};
    }
  }

  /// Replaces the file with [guides] (oldest answer first). Never throws.
  Future<void> write(Map<String, List<EpgEntry>> guides, {DateTime? now}) async {
    try {
      final doc = document(guides, now ?? DateTime.now(), limit);
      final text = guides.length > 100 ? await compute(_encode, doc) : _encode(doc);
      await replace(await path(), text);
    } catch (e) {
      debugPrint('GuideCache.write failed: $e');
    }
  }

  /// The file's contents for [guides]: the last [limit] channels that have anything left.
  static Map<String, Object> document(Map<String, List<EpgEntry>> guides, DateTime now, int limit) {
    final kept = <String, List<List<Object>>>{};
    for (final g in guides.entries) {
      final list = slim(g.value, now);
      if (list.isEmpty) continue;
      kept[g.key] = [
        for (final e in list) [e.start.millisecondsSinceEpoch ~/ 1000, e.stop.millisecondsSinceEpoch ~/ 1000, e.title],
      ];
    }
    for (final old in kept.keys.take(kept.length > limit ? kept.length - limit : 0).toList()) {
      kept.remove(old);
    }
    return {'v': 1, 'c': kept};
  }

  static String encode(Map<String, List<EpgEntry>> guides, DateTime now, int limit) => _encode(document(guides, now, limit));

  /// Writes beside [path], then renames, so closing the app halfway leaves the old file.
  static Future<void> replace(String path, String text) async {
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(path);
  }

  static String _encode(Map<String, Object> doc) => jsonEncode(doc);

  static Map<String, List<EpgEntry>> _decode((String, DateTime) message) {
    final (text, now) = message;
    final doc = jsonDecode(text) as Map<String, dynamic>;
    if (doc['v'] != 1) return {};
    DateTime at(Object? seconds) => DateTime.fromMillisecondsSinceEpoch((seconds as int) * 1000);
    final out = <String, List<EpgEntry>>{};
    for (final c in (doc['c'] as Map<String, dynamic>).entries) {
      final list = slim([
        for (final e in c.value as List) EpgEntry(title: (e as List)[2] as String, description: '', start: at(e[0]), stop: at(e[1])),
      ], now);
      if (list.isNotEmpty) out[c.key] = list;
    }
    return out;
  }
}
