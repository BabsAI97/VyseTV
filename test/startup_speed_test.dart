// What a start waits for: the intro is short, and a big saved or fetched playlist is read off
// the interface's thread.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/models/iptv/m3u_models.dart';
import 'package:vyse_tv/screens/shell/intro_screen.dart';
import 'package:vyse_tv/services/iptv/m3u_store.dart';

String saved(int channels) => jsonEncode([
      M3uPlaylist(
        id: 'a',
        name: 'Mine',
        sourceUrl: null,
        addedAt: 0,
        updatedAt: 0,
        epgUrl: 'http://g.example/x.xml',
        channels: [for (var i = 0; i < channels; i++) M3uChannel(name: 'Channel number $i', url: 'http://s.example/live/$i.m3u8', tvgId: 'c$i')],
      ).toJson(),
    ]);

void main() {
  test('the intro lasts under two seconds', () {
    expect(IntroScreen.length, lessThan(const Duration(seconds: 2)));
  });

  test('a big saved playlist is read off the interface\'s thread, a small one at once', () async {
    var sent = 0;
    Future<List<M3uPlaylist>> off(String raw) async {
      sent++;
      return const [];
    }

    expect((await M3uStore.decode(saved(3), offThread: off)).single.channels, hasLength(3));
    expect(sent, 0);
    final big = saved(5000);
    expect(big.length, greaterThan(M3uStore.heavy));
    await M3uStore.decode(big, offThread: off);
    expect(sent, 1);
    // and the real thing, through an isolate
    final read = (await M3uStore.decode(big)).single;
    expect(read.channels, hasLength(5000));
    expect(read.channels.last.tvgId, 'c4999');
    expect(read.epgUrl, 'http://g.example/x.xml');
  });

  test('a big fetched playlist parses the same through an isolate', () async {
    final text = '#EXTM3U\n${[for (var i = 0; i < 5000; i++) '#EXTINF:-1 tvg-id="c$i",Channel $i\nhttp://s.example/live/$i.m3u8'].join('\n')}';
    expect(text.length, greaterThan(M3uStore.heavy));
    final channels = await M3uFetcher.parse(text);
    expect(channels, hasLength(5000));
    expect(channels.last.name, 'Channel 4999');
  });
}
