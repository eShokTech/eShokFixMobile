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

/// One continuous visual for every startup gate. The shared clock prevents
/// the animation from restarting when storage, license and local auth gates
/// hand off to one another.
class CircuitStartupSplash extends StatefulWidget {
  const CircuitStartupSplash({super.key});

  @override
  State<CircuitStartupSplash> createState() => _CircuitStartupSplashState();
}

class _CircuitStartupSplashState extends State<CircuitStartupSplash>
    with SingleTickerProviderStateMixin {
  static const Duration _cycle = Duration(milliseconds: 3800);
  static final Stopwatch _startupClock = Stopwatch()..start();

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    final elapsed = _startupClock.elapsedMilliseconds % _cycle.inMilliseconds;
    final remaining = _cycle.inMilliseconds - elapsed;
    _controller = AnimationController(vsync: this, duration: _cycle)
      ..value = elapsed / _cycle.inMilliseconds;
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _controller.repeat();
      }
    });
    _controller.animateTo(
      1,
      duration: Duration(milliseconds: remaining),
      curve: Curves.linear,
    );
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
          LayoutBuilder(
            builder: (context, constraints) {
              final iconRect = Rect.fromCenter(
                center: constraints.biggest.center(Offset.zero),
                width: 320,
                height: 184,
              );
              return AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  size: constraints.biggest,
                  painter: LoginCircuitPainter(
                    progress: _controller.value,
                    chipRect: iconRect,
                  ),
                ),
              );
            },
          ),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final progress = Curves.easeInOutCubic.transform(
                (_controller.value * 1.35).clamp(0.0, 1.0),
              );
              final scale = .72 + (.28 * progress);
              final breathing = 1 + (.012 * (1 - (2 * _controller.value - 1).abs()));
              return Transform.scale(
                scale: scale * breathing,
                child: const SizedBox(
                  width: 320,
                  height: 184,
                  child: BrandLogo(fit: BoxFit.contain),
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

/// Shared circuit-light painter used by both login and cold-start animation.
class LoginCircuitPainter extends CustomPainter {
  const LoginCircuitPainter({required this.progress, required this.chipRect});

  final double progress;
  final Rect? chipRect;

  static const Color _trace = Color(0x1D6C4AB6);
  static const Color _glow = Color(0xFF9B79F2);

  @override
  void paint(Canvas canvas, Size size) {
    final chip = chipRect;
    if (chip == null || size.isEmpty) return;

    final insetChip = chip.inflate(5);
    final targets = <Offset>[
      Offset(insetChip.left + insetChip.width * .22, insetChip.top),
      Offset(insetChip.center.dx, insetChip.top),
      Offset(insetChip.right - insetChip.width * .22, insetChip.top),
      Offset(insetChip.right, insetChip.top + insetChip.height * .28),
      Offset(insetChip.right, insetChip.bottom - insetChip.height * .28),
      Offset(insetChip.left + insetChip.width * .22, insetChip.bottom),
      Offset(insetChip.center.dx, insetChip.bottom),
      Offset(insetChip.left, insetChip.top + insetChip.height * .5),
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

    final basePaint = Paint()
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
      final path = _route(starts[i], targets[i], i);
      canvas.drawPath(path, basePaint);
      final metric = path.computeMetrics().first;
      final distance = metric.length * progress.clamp(0.0, 1.0);
      if (distance > 0) {
        final pulse = Path()
          ..addPath(
            metric.extractPath(
              (distance - 34).clamp(0.0, distance),
              distance,
            ),
            Offset.zero,
          );
        canvas.drawPath(pulse, pulsePaint);
        final point = metric.getTangentForOffset(distance)?.position;
        if (point != null) {
          canvas.drawCircle(
            point,
            2.4,
            Paint()..color = _glow.withValues(alpha: .75),
          );
        }
      }
    }

    final glowStrength = ((progress - .72) / .28).clamp(0.0, 1.0);
    if (glowStrength > 0) {
      final border = RRect.fromRectAndRadius(
        chip.inflate(3),
        const Radius.circular(25),
      );
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .22 * glowStrength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
      );
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .72 * glowStrength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  Path _route(Offset start, Offset end, int index) {
    final path = Path()..moveTo(start.dx, start.dy);
    if (index.isEven) {
      final bendX = start.dx + (end.dx - start.dx) * .52;
      path.lineTo(bendX, start.dy);
      path.lineTo(bendX, end.dy);
    } else {
      final bendY = start.dy + (end.dy - start.dy) * .48;
      path.lineTo(start.dx, bendY);
      path.lineTo(end.dx, bendY);
    }
    path.lineTo(end.dx, end.dy);
    return path;
  }

  @override
  bool shouldRepaint(covariant LoginCircuitPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.chipRect != chipRect;
}
