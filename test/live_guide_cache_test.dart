// The Live TV guide kept on the device: what is written (slim, and no portal login), what the
// next run shows before the portal has answered, and the big channel list read off the
// interface's thread.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/live_tv/guide_cache.dart';
import 'package:vyse_tv/data/live_tv/live_guide.dart';
import 'package:vyse_tv/models/iptv/iptv_models.dart';
import 'package:vyse_tv/services/iptv/iptv_network.dart';

const portal = VerifiedPortal(
  portal: IptvPortal(url: 'http://tv.example:8080', username: 'someuser', password: 'sekret-pw'),
  name: 'p',
  expiry: '',
  maxConnections: '1',
  activeConnections: '0',
);

IptvStream channel(String id) => IptvStream(streamId: id, name: 'Channel $id', icon: '', categoryId: '', containerExt: 'ts', kind: 'live');

/// A programme from [from] to [to] hours from now (whole seconds, as the file keeps them).
EpgEntry show(String title, int from, int to, {DateTime? at}) {
  final now = at ?? DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000);
  return EpgEntry(title: title, description: 'A long description of $title', start: now.add(Duration(hours: from)), stop: now.add(Duration(hours: to)));
}

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'it never happened');
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('guide'));
  tearDown(() => dir.deleteSync(recursive: true));

  GuideCache cache() => GuideCache(folder: () async => dir);
  File file() => File('${dir.path}${Platform.pathSeparator}live_guide.json');
  GuideLoader loader(GuideFetch fetch) => GuideLoader(fetch: fetch, cache: cache(), settle: Duration.zero);

  test('the file holds the next day only, no descriptions and no portal login', () async {
    final first = loader((p, s, {required first, required limit}) async => [
          show('Aired', -3, -2),
          show('On now', -1, 1),
          show('Tonight', 5, 6),
          show('In two days', 48, 49),
        ]);
    first.want(portal, channel('7'));
    await until(() => first.guideOf(portal, channel('7')).value != null);
    await first.save();

    final text = file().readAsStringSync();
    expect(text, contains('On now'));
    expect(text, contains('Tonight'));
    expect(text, isNot(contains('Aired')));
    expect(text, isNot(contains('In two days')));
    expect(text, isNot(contains('description')));
    for (final secret in ['someuser', 'sekret-pw', 'tv.example']) {
      expect(text, isNot(contains(secret)));
    }
  });

  test('the next run shows the kept guide while the portal is still silent, then swaps in the answer', () async {
    final first = loader((p, s, {required first, required limit}) async => [show('Kept now', -1, 1), show('Kept next', 1, 2)]);
    first.want(portal, channel('7'));
    await until(() => first.guideOf(portal, channel('7')).value != null);
    await first.save();

    final answer = Completer<List<EpgEntry>>();
    var asked = 0;
    final second = loader((p, s, {required first, required limit}) {
      asked++;
      return answer.future;
    });
    // one row is on screen before the file is read, one appears after
    final early = second.guideOf(portal, channel('7'));
    second.want(portal, channel('7'));
    await second.restore();
    expect(early.value!.map((e) => e.title), ['Kept now', 'Kept next']);
    expect(early.value!.first.description, isEmpty);
    expect(second.guideOf(portal, channel('8')).value, isNull, reason: 'never kept');

    await until(() => asked == 1); // kept is not fresh: the portal is asked all the same
    answer.complete([show('Fresh now', -1, 1)]);
    await until(() => early.value!.first.title == 'Fresh now');
    expect(early.value!.first.description, isNotEmpty);
    await second.save();

    final third = loader((p, s, {required first, required limit}) async => const []);
    await third.restore();
    expect(third.guideOf(portal, channel('7')).value!.single.title, 'Fresh now');
  });

  test('saving before the file was read keeps what the file had', () async {
    await cache().write({GuideCache.keyFor(GuideLoader.keyOf(portal, channel('1'))): [show('Old channel', -1, 1)]});
    final run = loader((p, s, {required first, required limit}) async => [show('New channel', -1, 1)]);
    run.want(portal, channel('2'));
    await until(() => run.guideOf(portal, channel('2')).value != null);
    await run.save();
    expect(file().readAsStringSync(), allOf(contains('Old channel'), contains('New channel')));
  });

  test('a row asks for most of a day, so the kept copy lasts', () async {
    final limits = <int>[];
    final run = loader((p, s, {required first, required limit}) async {
      limits.add(limit);
      return const [];
    });
    run.want(portal, channel('1'));
    await until(() => limits.isNotEmpty);
    expect(limits, [GuideLoader.programmes]);
    expect(GuideLoader.programmes, greaterThanOrEqualTo(24));
  });

  test('a row holds descriptions only near now', () async {
    final run = loader((p, s, {required first, required limit}) async => [for (var h = 0; h < 6; h++) show('P$h', h, h + 1)]);
    run.want(portal, channel('1'));
    await until(() => run.guideOf(portal, channel('1')).value != null);
    final held = run.guideOf(portal, channel('1')).value!;
    expect(held, hasLength(6));
    expect([for (final e in held) e.description.isNotEmpty], [true, true, true, false, false, false]);
  });

  test('leaving the page writes what is waiting', () async {
    final run = loader((p, s, {required first, required limit}) async => [show('On now', -1, 1)]);
    run.addWatcher();
    run.want(portal, channel('1'));
    await until(() => run.guideOf(portal, channel('1')).value != null);
    expect(file().existsSync(), isFalse);
    run.removeWatcher();
    await until(() => file().existsSync());
  });

  test('programmes that have aired since are not shown, and a broken file is no guide', () async {
    final yesterday = DateTime.now().subtract(const Duration(hours: 30));
    await cache().write({'a': [show('Old', 0, 1, at: yesterday)]}, now: yesterday);
    expect(await cache().read(now: yesterday), hasLength(1));
    expect(await cache().read(), isEmpty);
    file().writeAsStringSync('{"v":1,"c":{"a":[[1');
    expect(await cache().read(), isEmpty);
  });

  test('only the most recently answered channels are kept, and a big file reads back', () async {
    final all = {for (var i = 0; i < GuideCache.maxChannels + 5; i++) 'c$i': [for (var h = 0; h < 6; h++) show('Programme $i-$h', h, h + 1)]};
    await cache().write(all);
    final back = await cache().read();
    expect(back, hasLength(GuideCache.maxChannels));
    expect(back.containsKey('c0'), isFalse);
    expect(back['c${GuideCache.maxChannels + 4}'], hasLength(6));
  });

  test('a big channel list is read off the interface\'s thread, a small one at once', () async {
    String list(int n) => jsonEncode([for (var i = 0; i < n; i++) {'stream_id': i, 'name': 'Channel number $i', 'category_id': '1'}]);
    var sent = 0;
    Future<List<IptvStream>> off((String, IptvSection) m) async {
      sent++;
      return const [];
    }

    expect(await IptvClient.decodeStreams(list(3), IptvSection.live, offThread: off), hasLength(3));
    expect(sent, 0);
    final big = list(5000);
    expect(big.length, greaterThan(IptvClient.heavyList));
    await IptvClient.decodeStreams(big, IptvSection.live, offThread: off);
    expect(sent, 1);
    // and the real thing, through an isolate
    final streams = await IptvClient.decodeStreams(big, IptvSection.live);
    expect(streams, hasLength(5000));
    expect(streams.last.name, 'Channel number 4999');
  });
}
