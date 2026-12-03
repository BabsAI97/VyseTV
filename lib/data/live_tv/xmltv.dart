// A reader of XMLTV guides that holds one element at a time. A guide is tens of megabytes of
// which a playlist wants a small part, and a TV has little memory: an XML tree of the whole
// file is never built, and a programme of a channel nobody asked about is dropped at its
// opening tag.

import 'dart:convert';

import '../../models/iptv/iptv_models.dart';

/// The channels wanted from a guide. Both map to the caller's own keys: [byId] from XMLTV
/// channel ids, [byName] from channel display names (for playlist entries whose id is missing or
/// unknown to the guide). Both are looked up in lower case.
class XmltvWanted {
  const XmltvWanted({this.byId = const {}, this.byName = const {}});
  final Map<String, Set<String>> byId;
  final Map<String, Set<String>> byName;
}

final _element = RegExp(r'<(programme|channel)[\s/>]');
final _attribute = RegExp(r'''([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
final _title = RegExp(r'<title\b[^>]*?(?<!/)>(.*?)</title>', dotAll: true);
final _desc = RegExp(r'<desc\b[^>]*?(?<!/)>(.*?)</desc>', dotAll: true);
final _displayName = RegExp(r'<display-name\b[^>]*?(?<!/)>(.*?)</display-name>', dotAll: true);
final _entity = RegExp(r'&(#x[0-9A-Fa-f]+|#\d+|amp|lt|gt|quot|apos);');
final _cdata = RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true);
final _time = RegExp(r'^\s*(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?\s*(?:([+-])(\d\d):?(\d\d))?');

/// The longest description kept.
const _longest = 200;

/// An element still not closed after this many characters is given up on (a broken file).
const _runaway = 1024 * 1024;

String _text(String raw) {
  String plain(String s) => s.replaceAllMapped(_entity, (m) {
        final e = m[1]!;
        if (e.startsWith('#')) {
          final code = e.startsWith('#x') ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
          return code == null || code > 0x10FFFF ? m[0]! : String.fromCharCode(code);
        }
        return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"}[e]!;
      });
  final out = StringBuffer();
  var at = 0;
  for (final m in _cdata.allMatches(raw)) {
    out
      ..write(plain(raw.substring(at, m.start)))
      ..write(m[1]);
    at = m.end;
  }
  out.write(plain(raw.substring(at)));
  return out.toString().trim();
}

/// "20261203213000 +0100" as local time; a time without an offset is UTC. Null if unreadable.
DateTime? xmltvTime(String? s) {
  final m = s == null ? null : _time.firstMatch(s);
  if (m == null) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  var t = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
  if (m[7] != null) {
    final offset = Duration(hours: n(8), minutes: n(9));
    t = m[7] == '+' ? t.subtract(offset) : t.add(offset);
  }
  return t.toLocal();
}

Map<String, String> _attributes(String tag) => {
      for (final m in _attribute.allMatches(tag)) m[1]!: _text(m[2] ?? m[3] ?? ''),
    };

class _Raw {
  _Raw(this.title, this.description, this.start, this.stop);
  final String title;
  final String description;
  final DateTime start;
  final DateTime? stop;
}

/// The programmes of [wanted] channels that touch [from]..[to], by the caller's keys, sorted by
/// start. [chunks] is the file's text, in pieces of any size.
Future<Map<String, List<EpgEntry>>> readXmltv(
  Stream<String> chunks, {
  required XmltvWanted wanted,
  required DateTime from,
  required DateTime to,
  Duration describe = const Duration(hours: 6),
}) async {
  // a programme starting after this keeps its title only (a TV has little memory)
  final describedUntil = from.add(describe);
  final found = <String, List<_Raw>>{};
  // what was found by display name alone: used only for keys no id gave anything
  final byName = <String, List<_Raw>>{};
  final nameSource = <String, String>{};
  // ids learnt from <channel> display names (a guide lists its channels before its programmes)
  final named = <String, Set<String>>{};

  void channel(String tag, String body) {
    final id = _attributes(tag)['id']?.toLowerCase();
    if (id == null || wanted.byId.containsKey(id)) return;
    for (final m in _displayName.allMatches(body)) {
      final keys = wanted.byName[_text(m[1]!).toLowerCase()];
      if (keys != null) (named[id] ??= {}).addAll(keys);
    }
  }

  void programme(String tag, String body) {
    final a = _attributes(tag);
    final id = a['channel']?.toLowerCase();
    if (id == null) return;
    final byId = wanted.byId[id];
    final keys = byId ?? named[id];
    if (keys == null) return;
    final start = xmltvTime(a['start']);
    final stop = xmltvTime(a['stop']);
    if (start == null || !start.isBefore(to)) return;
    if (!(stop ?? start.add(const Duration(hours: 4))).isAfter(from)) return;
    final title = _title.firstMatch(body);
    var description = start.isBefore(describedUntil) ? _text(_desc.firstMatch(body)?[1] ?? '') : '';
    if (description.length > _longest) description = '${description.substring(0, _longest)}…';
    final entry = _Raw(title == null ? '' : _text(title[1]!), description, start, stop);
    for (final key in keys) {
      if (byId != null) {
        (found[key] ??= []).add(entry);
      } else if (nameSource.putIfAbsent(key, () => id) == id) {
        // (two guide channels with one name: the first one only)
        (byName[key] ??= []).add(entry);
      }
    }
  }

  var held = '';
  await for (final chunk in chunks) {
    held += chunk;
    var at = 0;
    while (true) {
      // (searched from [at] without copying the rest: a guide is tens of megabytes)
      final opens = _element.allMatches(held, at).iterator;
      if (!opens.moveNext()) {
        // keep what could be the beginning of a tag cut in two
        final tail = held.length - 16;
        at = tail > at ? tail : at;
        break;
      }
      final open = opens.current;
      final start = open.start;
      final tagEnd = held.indexOf('>', start);
      if (tagEnd < 0) {
        at = start;
        break;
      }
      final tag = held.substring(start, tagEnd + 1);
      final name = open[1]!;
      var end = tagEnd + 1;
      var body = '';
      if (!tag.endsWith('/>')) {
        final close = held.indexOf('</$name>', end);
        if (close < 0) {
          at = held.length - start > _runaway ? tagEnd + 1 : start;
          if (at == start) break;
          continue;
        }
        body = held.substring(end, close);
        end = close + name.length + 3;
      }
      name == 'channel' ? channel(tag, body) : programme(tag, body);
      at = end;
    }
    held = held.substring(at);
  }

  return {
    for (final f in {...byName, ...found}.entries) f.key: _finish(f.value),
  };
}

/// Sorted, each given an end: its own, else the next one's start, else an hour.
List<EpgEntry> _finish(List<_Raw> list) {
  list.sort((a, b) => a.start.compareTo(b.start));
  return [
    for (final (i, e) in list.indexed)
      EpgEntry(
        title: e.title,
        description: e.description,
        start: e.start,
        stop: e.stop ?? (i + 1 < list.length ? list[i + 1].start : e.start.add(const Duration(hours: 1))),
      ),
  ];
}

/// The decoder a guide's first bytes ask for: Latin-1 where its opening line says so, else UTF-8.
Converter<List<int>, String> xmltvDecoder(List<int> head) {
  final prolog = String.fromCharCodes(head.take(200)).toLowerCase();
  final latin = RegExp('encoding\\s*=\\s*["\'](iso-8859-1|latin-?1|windows-1252)').hasMatch(prolog);
  return latin ? const Latin1Decoder(allowInvalid: true) : const Utf8Decoder(allowMalformed: true);
}
