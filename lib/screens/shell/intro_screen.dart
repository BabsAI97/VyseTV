import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart';
import '../../widgets/common.dart' show VyseMark;
import 'shell.dart';

/// Boot animation: the logo fades up in the dark, a light sweep crosses it, then the name rises
/// in. Everything sits on one centred column.
class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  /// Shown on every start, so it is short: the app waits for it.
  static const length = Duration(milliseconds: 1600);

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> with SingleTickerProviderStateMixin {
  // (the boot animation plays in full everywhere: it is shown once, over nothing else)
  late final _c = AnimationController(vsync: this, duration: IntroScreen.length, animationBehavior: AnimationBehavior.preserve);
  bool _leaving = false;

  Animation<double> _seg(double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      CurvedAnimation(parent: _c, curve: Interval(a, b, curve: curve));

  late final _logo = _seg(0, .3);
  late final _sweep = _seg(.4, .68, Curves.easeInOut);
  late final _tagline = _seg(.76, .9);
  late final _exit = _seg(.92, 1, Curves.easeInCubic);

  @override
  void initState() {
    super.initState();
    HomeFeed.instance.warmUp();
    _c.forward().whenComplete(_goHome);
  }

  void _goHome() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (_, _, _) => const AppShell(),
      transitionsBuilder: (_, a, _, child) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(scale: Tween(begin: 1.03, end: 1.0).animate(t), child: child),
        );
      },
    ));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final markSize = (shortest * .34).clamp(140.0, 240.0);
    final wordSize = (markSize * .24).clamp(30.0, 50.0);

    return Scaffold(
      backgroundColor: VyseColors.bg,
      // A tap skips the intro; so does OK, Space or Back on a keyboard, a remote or a controller.
      body: CallbackShortcuts(
       bindings: {
         for (final key in [
           LogicalKeyboardKey.enter,
           LogicalKeyboardKey.numpadEnter,
           LogicalKeyboardKey.select,
           LogicalKeyboardKey.gameButtonA,
           LogicalKeyboardKey.space,
           LogicalKeyboardKey.escape,
           LogicalKeyboardKey.goBack,
           LogicalKeyboardKey.browserBack,
           LogicalKeyboardKey.gameButtonB,
         ])
           SingleActivator(key, includeRepeats: false): _goHome,
       },
       child: Focus(
        autofocus: true,
        skipTraversal: true, // it only listens for those keys: nothing to put a ring on
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _goHome,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final exit = _exit.value;
            return Opacity(
              opacity: 1 - exit,
              child: Transform.scale(
                scale: 1 + exit * .06,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Opacity(
                      opacity: _logo.value,
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - _logo.value)),
                        child: _Logo(size: markSize, sweep: _sweep.value),
                      ),
                    ),
                    SizedBox(height: markSize * .14),
                    _RisingWordmark(progress: _c.value, fontSize: wordSize),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: _tagline.value,
                      child: Transform.translate(
                        offset: Offset(0, 6 * (1 - _tagline.value)),
                        child: const _SpacedText('FIND YOUR NEXT OBSESSION', spacing: 3.2),
                      ),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
       ),
      ),
    );
  }
}

/// The logo, with the light sweep.
class _Logo extends StatelessWidget {
  const _Logo({required this.size, required this.sweep});
  final double size;
  final double sweep;

  @override
  Widget build(BuildContext context) {
    final Widget logo = VyseMark(size: size);
    if (sweep <= 0 || sweep >= 1) return logo;
    return ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (r) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: const [Color(0x00FFFFFF), Color(0x44FFFFFF), Color(0x00FFFFFF)],
        stops: const [.42, .5, .58],
        transform: _Shift(-r.width + sweep * r.width * 3),
      ).createShader(Offset.zero & r.size),
      child: logo,
    );
  }
}

class _Shift extends GradientTransform {
  const _Shift(this.dx);
  final double dx;
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(dx, 0, 0);
}

class _RisingWordmark extends StatelessWidget {
  const _RisingWordmark({required this.progress, required this.fontSize});
  final double progress;
  final double fontSize;

  static const _letters = ['R', 'a', 'b', 'b', 'i', 't', ' ', 'E', 'a', 'r', 's'];

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < _letters.length; i++)
          Builder(builder: (_) {
            final start = .5 + i * .024;
            final t = Curves.easeOutCubic.transform(((progress - start) / .14).clamp(0.0, 1.0));
            final ears = i >= 7;
            return Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, fontSize * .45 * (1 - t)),
                child: Text(
                  _letters[i],
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.5,
                    height: 1,
                    color: ears ? VyseColors.accent : VyseColors.text,
                    shadows: ears ? [Shadow(color: VyseColors.accentHot.withValues(alpha: .5 * t), blurRadius: 20)] : null,
                  ),
                ),
              ),
            );
          }),
      ]);
}

/// Letter-spaced text that stays optically centred (Flutter adds the spacing after the last glyph too).
class _SpacedText extends StatelessWidget {
  const _SpacedText(this.text, {required this.spacing});
  final String text;
  final double spacing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: spacing),
        child: Text(
          text,
          style: TextStyle(
            color: VyseColors.textFaint,
            fontSize: 11.5,
            letterSpacing: spacing,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
