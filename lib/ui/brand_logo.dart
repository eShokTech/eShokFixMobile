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

/// Startup animation reuses the lilac circuit pulses from the login screen.
/// It stays deliberately lightweight while SQLite, license and Lectura restore.
class CircuitStartupSplash extends StatefulWidget {
  const CircuitStartupSplash({super.key, this.message = 'Iniciando eShokFix…'});
  final String message;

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
      duration: const Duration(milliseconds: 3800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    body: Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: _StartupCircuitPainter(progress: _controller.value),
          ),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ColorFiltered(
                colorFilter: ColorFilter.mode(Colors.black, BlendMode.srcIn),
                child: const SizedBox(
                  width: 154,
                  height: 112,
                  child: BrandLogo(),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                widget.message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _StartupCircuitPainter extends CustomPainter {
  const _StartupCircuitPainter({required this.progress});

  final double progress;
  static const Color _trace = Color(0x1D6C4AB6);
  static const Color _glow = Color(0xFF9B79F2);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final chip = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: 172,
      height: 132,
    );
    final inset = chip.inflate(5);
    final targets = <Offset>[
      Offset(inset.left + inset.width * .22, inset.top),
      Offset(inset.center.dx, inset.top),
      Offset(inset.right - inset.width * .22, inset.top),
      Offset(inset.right, inset.top + inset.height * .28),
      Offset(inset.right, inset.bottom - inset.height * .28),
      Offset(inset.left + inset.width * .22, inset.bottom),
      Offset(inset.center.dx, inset.bottom),
      Offset(inset.left, inset.top + inset.height * .5),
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
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5);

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
      final distance = metric.length * progress;
      if (distance > 0) {
        canvas.drawPath(
          metric.extractPath((distance - 34).clamp(0.0, distance), distance),
          pulsePaint,
        );
        final point = metric.getTangentForOffset(distance)?.position;
        if (point != null) {
          canvas.drawCircle(point, 2.4, Paint()..color = _glow.withValues(alpha: .75));
        }
      }
    }

    final strength = ((progress - .72) / .28).clamp(0.0, 1.0);
    if (strength > 0) {
      final border = RRect.fromRectAndRadius(chip.inflate(3), const Radius.circular(25));
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .22 * strength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
      );
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .72 * strength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StartupCircuitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
