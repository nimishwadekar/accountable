import 'package:flutter/material.dart';

import '../theme/design_tokens.dart';

/// Tree connector that links a parent account row to one of its child rows.
///
/// Draws a vertical segment from the top edge — continuing the line started by
/// the parent or an earlier sibling — and a horizontal elbow into the child
/// row. The last child stops the vertical line at its elbow.
class AccountTreeGuide extends StatelessWidget {
  const AccountTreeGuide({
    super.key,
    required this.isLast,
    this.width = guideWidth,
  });

  /// Horizontal space the guide occupies, including the elbow.
  static const guideWidth = 20.0;

  final bool isLast;

  /// Total horizontal space the guide occupies, including the elbow.
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.brightness == Brightness.light
        ? AppColors.border
        : AppColors.border.withValues(alpha: 0.45);
    return SizedBox(
      width: width,
      child: CustomPaint(
        key: const ValueKey('account-tree-guide'),
        painter: _AccountTreeGuidePainter(
          color: color,
          isLast: isLast,
          rtl: Directionality.of(context) == TextDirection.rtl,
        ),
      ),
    );
  }
}

class _AccountTreeGuidePainter extends CustomPainter {
  const _AccountTreeGuidePainter({
    required this.color,
    required this.isLast,
    required this.rtl,
  });

  final Color color;
  final bool isLast;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final lineX = size.width / 2;
    final centerY = size.height / 2;
    final elbowEnd = rtl ? 0.0 : size.width;
    final path = Path()
      ..moveTo(lineX, 0)
      ..lineTo(lineX, isLast ? centerY : size.height)
      ..moveTo(lineX, centerY)
      ..lineTo(elbowEnd, centerY);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_AccountTreeGuidePainter oldDelegate) =>
      oldDelegate.isLast != isLast ||
      oldDelegate.rtl != rtl ||
      oldDelegate.color != color;
}
