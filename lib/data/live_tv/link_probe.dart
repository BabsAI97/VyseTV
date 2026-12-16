// Says what looks wrong when a stream keeps stalling: this device's Wi-Fi, the internet line, or
// the channel's own server. From measurements, not a guess (plans/stream-resilience-2026-12-16.md).
//
//  - Wi-Fi: round trips to the router (a TCP connect to its usual address, x.x.x.1; a refused
//    connection answers at once, so it still times the hop) and how many are lost;
//  - internet: a 1.5 MB download from a large public host (Cloudflare's speed test), timed;
//  - source: a TCP connect to the channel's own host and port. Never a request for the channel
//    itself: a line allows one connection, and a second would cut the one playing.
// [classify] is pure, so what it says for each set of numbers is tested.
import 'dart:async';
import 'dart:io';

enum LinkCause { wifi, internet, source, unknown }

/// What was measured. Null: not measured (or could not be).
class LinkMeasure {
  const LinkMeasure({this.routerMs, this.routerLoss = 0, this.internetMbps, this.internetFailed = false, this.sourceMs, this.sourceFailed = false, this.needMbps = 6});

  /// Median round trip to the router, ms. Null: no router address found (mobile data, a VPN).
  final int? routerMs;

  /// Share of the router tries that got no answer, 0 to 1.
  final double routerLoss;

  /// Download speed to the reference host.
  final double? internetMbps;

  /// The reference download failed outright.
  final bool internetFailed;

  /// Time to open a connection to the channel's host, ms.
  final int? sourceMs;
  final bool sourceFailed;

  /// What the stream needs (a live channel is 2 to 8 Mbps).
  final double needMbps;
}

class LinkVerdict {
  const LinkVerdict(this.cause, this.headline, this.detail);
  final LinkCause cause;
  final String headline;

  /// The numbers behind it, for the screen and the report.
  final String detail;
}

class LinkProbe {
  /// What the numbers say. Order matters: a bad hop to the router explains a slow download, and
  /// a slow download explains a slow channel, so the nearest bad link wins.
  static LinkVerdict classify(LinkMeasure m) {
    final facts = <String>[
      if (m.routerMs != null) 'router ${m.routerMs} ms, ${(m.routerLoss * 100).round()}% lost',
      if (m.internetFailed) 'internet test failed' else if (m.internetMbps != null) 'internet ${m.internetMbps!.toStringAsFixed(1)} Mbps',
      if (m.sourceFailed) 'channel server unreachable' else if (m.sourceMs != null) 'channel server ${m.sourceMs} ms',
    ].join(' · ');

    final wifiBad = (m.routerMs != null && (m.routerMs! > 100 || m.routerLoss >= .3)) || (m.routerMs == null && m.routerLoss >= .5);
    if (wifiBad) {
      return LinkVerdict(LinkCause.wifi, 'Weak Wi-Fi', 'Your device is struggling to reach your router, so the picture stalls before the internet is involved. Move closer or use a cable. ($facts)');
    }
    final slow = m.internetMbps != null && m.internetMbps! < (m.needMbps * 2 < 8 ? 8 : m.needMbps * 2);
    if (m.internetFailed || slow) {
      return LinkVerdict(LinkCause.internet, 'Slow internet', 'Your Wi-Fi reaches the router fine, but the internet line is slow or dropping out: your provider or the router\'s connection to it. ($facts)');
    }
    final sourceBad = m.sourceFailed || (m.sourceMs != null && m.sourceMs! > 1500);
    if (sourceBad) {
      return LinkVerdict(LinkCause.source, 'Channel server trouble', 'Your Wi-Fi and internet are fine, but the channel\'s server is slow to answer or down. Nothing on your side will fix this. ($facts)');
    }
    if (m.routerMs == null && m.internetMbps == null) {
      return LinkVerdict(LinkCause.unknown, 'Could not tell', 'No measurements came back. ($facts)');
    }
    return LinkVerdict(LinkCause.source, 'Likely the channel itself', 'Wi-Fi and internet test well and the server answers, so the feed is probably the weak point: the stream stops on the provider\'s side. ($facts)');
  }

  /// Measures now (about 6 s at most). [channelUrl]'s host is the source.
  static Future<LinkVerdict> run(String channelUrl, {double needMbps = 6}) async {
    final results = await Future.wait<Object?>([_router(), _internet(), _source(channelUrl)]);
    final r = results[0] as (int?, double);
    final net = results[1] as (double?, bool);
    final src = results[2] as (int?, bool);
    return classify(LinkMeasure(routerMs: r.$1, routerLoss: r.$2, internetMbps: net.$1, internetFailed: net.$2, sourceMs: src.$1, sourceFailed: src.$2, needMbps: needMbps));
  }

  static Future<int?> _connect(String host, int port, Duration limit) async {
    final sw = Stopwatch()..start();
    try {
      final s = await Socket.connect(host, port, timeout: limit);
      s.destroy();
      return sw.elapsedMilliseconds;
    } on SocketException catch (e) {
      // refused: the host answered, so the hop is timed
      final code = e.osError?.errorCode;
      if (code == 111 || code == 61) return sw.elapsedMilliseconds;
      return null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<(int?, double)> _router() async {
    String? gateway;
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final p = a.address.split('.');
          final priv = p[0] == '192' && p[1] == '168' || p[0] == '10' || (p[0] == '172' && (int.tryParse(p[1]) ?? 0) >= 16 && (int.tryParse(p[1]) ?? 0) <= 31);
          if (priv && gateway == null) gateway = '${p[0]}.${p[1]}.${p[2]}.1';
        }
      }
    } catch (_) {
      return (null, 1.0);
    }
    if (gateway == null) return (null, 1.0);
    final times = await Future.wait([for (var i = 0; i < 5; i++) _connect(gateway, 443, const Duration(milliseconds: 800))]);
    final ok = [for (final t in times) ?t]..sort();
    final loss = 1 - ok.length / times.length;
    return (ok.isEmpty ? null : ok[ok.length ~/ 2], loss);
  }

  static Future<(double?, bool)> _internet() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse('https://speed.cloudflare.com/__down?bytes=1500000')).timeout(const Duration(seconds: 4));
      final res = await req.close().timeout(const Duration(seconds: 4));
      var n = 0;
      await for (final c in res.timeout(const Duration(seconds: 5))) {
        n += c.length;
      }
      final secs = sw.elapsedMilliseconds / 1000;
      if (n < 100000 || secs <= 0) return (null, true);
      return (n * 8 / 1e6 / secs, false);
    } catch (_) {
      return (null, true);
    } finally {
      client.close(force: true);
    }
  }

  static Future<(int?, bool)> _source(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return (null, false);
    final port = u.hasPort ? u.port : (u.scheme == 'https' ? 443 : 80);
    final ms = await _connect(u.host, port, const Duration(seconds: 3));
    return (ms, ms == null);
  }
}
