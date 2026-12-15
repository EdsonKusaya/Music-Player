import 'package:flutter/material.dart';

const _cadenceGold = Color(0xFFF59E0B);

class CadenceLogo extends StatelessWidget {
  const CadenceLogo({required this.size, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _CadenceLogoPainter()),
      );
}

class _CadenceLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.45;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0xFF171A21)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = _cadenceGold
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * 0.045,
    );
    for (final factor in [0.73, 0.49]) {
      canvas.drawCircle(
        center,
        radius * factor,
        Paint()
          ..color = const Color(0xFF414651)
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.shortestSide * 0.025,
      );
    }
    canvas.drawCircle(center, radius * 0.27, Paint()..color = _cadenceGold);

    final barWidth = size.shortestSide * 0.065;
    final barGap = size.shortestSide * 0.045;
    final heights = [0.2, 0.34, 0.25, 0.4];
    final totalWidth = barWidth * heights.length + barGap * (heights.length - 1);
    final left = center.dx - totalWidth / 2;
    final paint = Paint()
      ..color = const Color(0xFF171A21)
      ..style = PaintingStyle.fill;
    for (var index = 0; index < heights.length; index++) {
      final height = size.shortestSide * heights[index];
      final rect = Rect.fromLTWH(
        left + index * (barWidth + barGap),
        center.dy - height / 2,
        barWidth,
        height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
