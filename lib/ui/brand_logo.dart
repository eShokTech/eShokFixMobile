import 'package:material_ui/material_ui.dart';

/// High-resolution official eShokFix mark shared by sign-in and dashboard.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.fit = BoxFit.contain});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/branding/1000003537.png',
    fit: fit,
    alignment: Alignment.center,
    semanticLabel: 'eShokFix',
    filterQuality: FilterQuality.high,
    gaplessPlayback: true,
  );
}
