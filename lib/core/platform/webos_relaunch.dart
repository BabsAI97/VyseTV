import 'package:flutter/services.dart';

import 'webos.dart';

/// The remote's Guide key, pressed anywhere on the TV.
///
/// webOS keeps Guide a system key (its own keyaction config decides what it opens); the TV
/// is told, once and outside the app (tool/webos/keyaction-overlay.json), to launch VyseTV
/// for it instead of the system's own Live Menu. SAM then tells the native side
/// (packages/vyse_webos/webos/vyse_webos_plugin.cc, registerApp) every time: whether VyseTV
/// was not running (a cold start) or already was (a relaunch), the same way either time.
abstract final class WebosRelaunch {
  static const _channel = MethodChannel('vyse/webos_relaunch');
  static bool _listening = false;

  /// Calls [onGuide] for every Guide press from here on, and once more now if one arrived
  /// before this was called (a cold start: the launch that started the app was itself the
  /// Guide press, so the native side had no listener yet to tell).
  static Future<void> listen(void Function() onGuide) async {
    if (!WebOS.isTv || _listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openGuide') onGuide();
      return null;
    });
    try {
      final pending = await _channel.invokeMethod<bool>('pendingGuide');
      if (pending ?? false) onGuide();
    } catch (_) {
      // (no native side: not an LG TV, or a build without it)
    }
  }
}
