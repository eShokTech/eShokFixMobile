import 'package:material_ui/material_ui.dart';

/// Official wordmark used in the sign-in and dashboard UI.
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

/// Continues Android's launcher-icon zoom without introducing a separate
/// welcome screen. The exact launcher artwork stays centered while lilac
/// circuit pulses travel around it until local startup is ready.
class CircuitStartupSplash extends StatefulWidget {
  const CircuitStartupSplash({super.key});

  @override
  State<CircuitStartupSplash> createState() => _CircuitStartupSplashState();
}

class _CircuitStartupSplashState extends State<CircuitStartupSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF8F7FB),
    body: SizedBox.expand(
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              size: Size.infinite,
              painter: _StartupCircuitPainter(progress: _controller.value),
            ),
          ),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final pulse = 1 + (0.018 * (0.5 - (0.5 - _controller.value).abs()) * 2);
              return Transform.scale(
                scale: pulse,
                child: Image.asset(
                  'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
                  width: 132,
                  height: 132,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                  gaplessPlayback: true,
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _StartupCircuitPainter extends CustomPainter {
  const _StartupCircuitPainter({required this.progress});

  final double progress;
  static const Color _trace = Color(0x246C4AB6);
  static const Color _glow = Color(0xFF9B79F2);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    final iconBounds = Rect.fromCenter(
      center: center,
      width: 156,
      height: 156,
    );
    final targets = <Offset>[
      Offset(iconBounds.left + 35, iconBounds.top),
      Offset(center.dx, iconBounds.top),
      Offset(iconBounds.right - 35, iconBounds.top),
      Offset(iconBounds.right, center.dy - 35),
      Offset(iconBounds.right, center.dy + 35),
      Offset(iconBounds.left + 35, iconBounds.bottom),
      Offset(center.dx, iconBounds.bottom),
      Offset(iconBounds.left, center.dy),
    ];
    final starts = <Offset>[
      Offset(size.width * .08, 0),
      Offset(size.width * .50, 0),
      Offset(size.width * .92, 0),
      Offset(size.width, size.height * .30),
      Offset(size.width, size.height * .76),
      Offset(size.width * .18, size.height),
      Offset(size.width * .76, size.height),
      Offset(0, size.height * .56),
    ];
    final base = Paint()
      ..color = _trace
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final pulsePaint = Paint()
      ..color = _glow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    for (var i = 0; i < starts.length; i++) {
      final path = Path()..moveTo(starts[i].dx, starts[i].dy);
      if (i.isEven) {
        final bendX = starts[i].dx + (targets[i].dx - starts[i].dx) * .52;
        path.lineTo(bendX, starts[i].dy);
        path.lineTo(bendX, targets[i].dy);
      } else {
        final bendY = starts[i].dy + (targets[i].dy - starts[i].dy) * .48;
        path.lineTo(starts[i].dx, bendY);
        path.lineTo(targets[i].dx, bendY);
      }
      path.lineTo(targets[i].dx, targets[i].dy);
      canvas.drawPath(path, base);

      final metric = path.computeMetrics().first;
      final phase = (progress + i * .125) % 1.0;
      final distance = metric.length * phase;
      final tail = (distance - 42).clamp(0.0, metric.length);
      canvas.drawPath(metric.extractPath(tail, distance), pulsePaint);
      final point = metric.getTangentForOffset(distance)?.position;
      if (point != null) {
        canvas.drawCircle(
          point,
          2.5,
          Paint()..color = _glow.withValues(alpha: .8),
        );
      }
    }

    final halo = Paint()
      ..color = _glow.withValues(alpha: .10 + (.07 * (1 - (progress - .5).abs() * 2)))
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22);
    canvas.drawCircle(center, 92, halo);
  }

  @override
  bool shouldRepaint(covariant _StartupCircuitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
