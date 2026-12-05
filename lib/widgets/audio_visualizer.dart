import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Smooth state-driven emerald audio visualizer bars synced to playback state.
class AudioVisualizer extends StatefulWidget {
  const AudioVisualizer({
    super.key,
    required this.isPlaying,
    this.speed = 1.0,
    this.barCount = 24,
    this.height = 34,
    this.barWidth = 3.5,
    this.barSpacing = 2.0,
    this.color = AppTheme.accentBright,
  });

  final bool isPlaying;
  final double speed;
  final int barCount;
  final double height;
  final double barWidth;
  final double barSpacing;
  final Color color;

  @override
  State<AudioVisualizer> createState() => _AudioVisualizerState();
}

class _AudioVisualizerState extends State<AudioVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _durationForSpeed(widget.speed),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AudioVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.speed != widget.speed) {
      _controller.duration = _durationForSpeed(widget.speed);
      if (widget.isPlaying) {
        _controller.repeat();
      }
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      if (widget.isPlaying) {
        _controller.repeat();
      } else {
        _controller.stop();
      }
    }
  }

  Duration _durationForSpeed(double speed) {
    final ms = (1100 / speed.clamp(0.5, 2.0)).round();
    return Duration(milliseconds: ms);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final phase = _controller.value * 2 * pi;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List<Widget>.generate(widget.barCount, (index) {
              final normalized = widget.isPlaying
                  ? (0.28 +
                      0.72 *
                          (0.5 +
                              0.5 *
                                  sin(phase + index * 0.55) *
                                  cos(phase * 0.5 + index * 0.27)))
                  : 0.16;
              final barHeight =
                  (widget.height * normalized).clamp(4.0, widget.height);
              return Container(
                width: widget.barWidth,
                height: barHeight,
                margin: EdgeInsets.symmetric(horizontal: widget.barSpacing),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      AppTheme.accent.withValues(alpha: 0.7),
                      widget.color,
                    ],
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
