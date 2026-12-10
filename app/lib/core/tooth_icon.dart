import 'package:material_ui/material_ui.dart';

/// A simple molar glyph (Material Icons has no tooth).
class ToothIcon extends StatelessWidget {
  const ToothIcon({super.key, this.size = 24, this.color});
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Center(
        child: SizedBox.square(dimension: size, child: CustomPaint(painter: _ToothPainter(color ?? IconTheme.of(context).color ?? Colors.black))),
      );
}

class _ToothPainter extends CustomPainter {
  _ToothPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final p = Path()
      ..moveTo(w * 0.18, h * 0.16)
      ..cubicTo(w * 0.30, h * 0.04, w * 0.42, h * 0.10, w * 0.50, h * 0.15)
      ..cubicTo(w * 0.58, h * 0.10, w * 0.70, h * 0.04, w * 0.82, h * 0.16)
      ..cubicTo(w * 0.94, h * 0.28, w * 0.90, h * 0.48, w * 0.82, h * 0.60)
      ..cubicTo(w * 0.78, h * 0.72, w * 0.76, h * 0.92, w * 0.66, h * 0.92)
      ..cubicTo(w * 0.58, h * 0.92, w * 0.58, h * 0.70, w * 0.50, h * 0.70)
      ..cubicTo(w * 0.42, h * 0.70, w * 0.42, h * 0.92, w * 0.34, h * 0.92)
      ..cubicTo(w * 0.24, h * 0.92, w * 0.22, h * 0.72, w * 0.18, h * 0.60)
      ..cubicTo(w * 0.10, h * 0.48, w * 0.06, h * 0.28, w * 0.18, h * 0.16)
      ..close();
    canvas.drawPath(p, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = s.width * 0.085..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(covariant _ToothPainter old) => old.color != color;
}
