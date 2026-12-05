import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Unified rounded artwork widget with memory/disk-efficient caching and fallback.
class ArtworkImage extends StatelessWidget {
  const ArtworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.borderRadius = 8,
    this.memCacheWidth = 256,
    this.memCacheHeight,
    this.maxWidthDiskCache,
    this.maxHeightDiskCache,
    this.fadeInDuration = const Duration(milliseconds: 150),
    this.fallbackIcon = Icons.music_note_rounded,
    this.iconSize = 28,
  });

  final String url;
  final double? width;
  final double? height;
  final double borderRadius;
  final int memCacheWidth;
  final int? memCacheHeight;
  final int? maxWidthDiskCache;
  final int? maxHeightDiskCache;
  final Duration fadeInDuration;
  final IconData fallbackIcon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final effectiveMemHeight = memCacheHeight ?? memCacheWidth;
    final effectiveDiskWidth = maxWidthDiskCache ?? (memCacheWidth * 2);
    final effectiveDiskHeight = maxHeightDiskCache ?? effectiveDiskWidth;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: width,
        height: height,
        child: url.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                memCacheWidth: memCacheWidth,
                memCacheHeight: effectiveMemHeight,
                maxWidthDiskCache: effectiveDiskWidth,
                maxHeightDiskCache: effectiveDiskHeight,
                fadeInDuration: fadeInDuration,
                fadeOutDuration: const Duration(milliseconds: 100),
                useOldImageOnUrlChange: true,
                placeholder: (_, __) => _placeholder(),
                errorWidget: (_, __, ___) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: AppTheme.surfaceElevated,
      alignment: Alignment.center,
      child: Icon(
        fallbackIcon,
        size: iconSize,
        color: AppTheme.textSecondary,
      ),
    );
  }
}
