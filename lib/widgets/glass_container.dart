import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Frosted green-tinted glassmorphic container for cards, bars, and overlays.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 16,
    this.padding,
    this.margin,
    this.blurSigma = 16,
    this.tintColor,
    this.borderColor,
    this.opacity = 0.72,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blurSigma;
  final Color? tintColor;
  final Color? borderColor;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final baseColor = tintColor ?? AppTheme.surface;
    final effectiveBorder =
        borderColor ?? AppTheme.accent.withValues(alpha: 0.22);

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  baseColor.withValues(alpha: opacity),
                  AppTheme.background.withValues(alpha: (opacity + 0.12).clamp(0.0, 0.95)),
                ],
              ),
              border: Border.all(color: effectiveBorder, width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
