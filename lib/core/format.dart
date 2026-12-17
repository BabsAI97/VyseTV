const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Oct 9, 2026
String fmtDate(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// 1h 36m, or "45m / ep" for series.
String fmtRuntime(int minutes, {bool perEpisode = false}) {
  final h = minutes ~/ 60, m = minutes % 60;
  final s = h == 0 ? '${m}m' : (m == 0 ? '${h}h' : '${h}h ${m}m');
  return perEpisode ? '$s / ep' : s;
}

/// 1.2M, 34K, 950
String fmtCompact(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)}M'
    : n >= 1000
        ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}K'
        : '$n';

String fmtMoney(int n) => '\$${fmtCompact(n)}';

/// 40,002
String fmtThousands(int n) => n.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m.group(1)},');

/// Whether [text] is an id rather than words: hexadecimal digits (and dashes) with a number in
/// them, like `e9ec1f9a6` or a UUID. Some IPTV portals put one where a programme's title or a
/// channel's category goes (a Samsung tester saw `e9ec1f9a6` under every channel), and it is
/// left out wherever such a line is shown.
final _idRe = RegExp(r'^(?=.*\d)[0-9a-f-]{6,64}$', caseSensitive: false);
bool looksLikeId(String text) => _idRe.hasMatch(text.trim());
