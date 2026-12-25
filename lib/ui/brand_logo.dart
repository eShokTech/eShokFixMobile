import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Official eShokFix product mark, shared by setup and the dashboard.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.fit = BoxFit.contain});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: ColorFiltered(
          colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
          child: Image.asset(
            'assets/branding/eshokfix_logo.png',
            fit: fit,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
      Image.asset(
        'assets/branding/eshokfix_logo.png',
        fit: fit,
        semanticLabel: 'eShokFix',
        filterQuality: FilterQuality.high,
      ),
    ],
  );
}
