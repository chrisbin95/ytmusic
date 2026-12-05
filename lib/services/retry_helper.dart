import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'media/media_contracts.dart';

/// Configuration for bounded exponential backoff with random jitter.
class RetryPolicy {
  const RetryPolicy({
    this.maxAttempts = 3,
    this.initialDelay = const Duration(milliseconds: 350),
    this.maxDelay = const Duration(seconds: 8),
    this.jitterFactor = 0.25,
  });

  final int maxAttempts;
  final Duration initialDelay;
  final Duration maxDelay;
  final double jitterFactor;
}

/// Executes [action] with bounded exponential backoff, random jitter,
/// `Retry-After` support, and cooperative [CancellationToken] checks.
Future<T> withRetry<T>(
  Future<T> Function() action, {
  int maxAttempts = 3,
  Duration initialDelay = const Duration(milliseconds: 350),
  Duration maxDelay = const Duration(seconds: 8),
  double jitterFactor = 0.25,
  CancellationToken? cancellationToken,
  Random? random,
  Future<void> Function(Duration delay)? sleep,
}) async {
  final rng = random ?? Random();
  final delayFn = sleep ?? Future<void>.delayed;
  var attempt = 0;
  var baseDelay = initialDelay;

  while (true) {
    cancellationToken?.throwIfCancelled();
    attempt++;
    try {
      return await action();
    } catch (error) {
      cancellationToken?.throwIfCancelled();
      final retryable = isTransientError(error);
      if (!retryable || attempt >= maxAttempts) {
        rethrow;
      }

      final waitDuration = computeRetryDelay(
        baseDelay: baseDelay,
        maxDelay: maxDelay,
        jitterFactor: jitterFactor,
        retryAfter: error is StreamResolutionException ? error.retryAfter : null,
        random: rng,
      );

      await delayFn(waitDuration);
      cancellationToken?.throwIfCancelled();

      final doubledMs = baseDelay.inMilliseconds * 2;
      baseDelay = Duration(
        milliseconds: min(doubledMs, maxDelay.inMilliseconds),
      );
    }
  }
}

/// Computes the next bounded backoff delay, honoring [retryAfter] if present
/// and applying +/- [jitterFactor] randomization.
Duration computeRetryDelay({
  required Duration baseDelay,
  Duration maxDelay = const Duration(seconds: 8),
  double jitterFactor = 0.25,
  Duration? retryAfter,
  Random? random,
}) {
  final clampedMaxMs = maxDelay.inMilliseconds;
  if (retryAfter != null && retryAfter > Duration.zero) {
    return Duration(milliseconds: min(retryAfter.inMilliseconds, clampedMaxMs));
  }

  final cappedBaseMs = min(baseDelay.inMilliseconds, clampedMaxMs);
  if (jitterFactor <= 0 || cappedBaseMs <= 0) {
    return Duration(milliseconds: cappedBaseMs);
  }

  final rng = random ?? Random();
  // Random factor in [1 - jitterFactor, 1 + jitterFactor].
  final multiplier = 1.0 + ((rng.nextDouble() * 2.0) - 1.0) * jitterFactor;
  final jitteredMs = (cappedBaseMs * multiplier).round().clamp(0, clampedMaxMs);
  return Duration(milliseconds: jitteredMs);
}

/// Distinguishes transient failures (network, timeouts, 429, 5xx) from
/// permanent failures (401, 403, 404, 410, 416, invalid URI, unsupported format).
bool isTransientError(Object error) {
  if (error is StreamResolutionException) {
    return error.isTransient;
  }
  if (error is SocketException || error is TimeoutException) return true;
  final msg = error.toString().toLowerCase();
  if (msg.contains('401') ||
      msg.contains('403') ||
      msg.contains('404') ||
      msg.contains('410') ||
      msg.contains('416') ||
      msg.contains('unsupported') ||
      msg.contains('cancelled')) {
    return false;
  }
  return msg.contains('socketexception') ||
      msg.contains('timeout') ||
      msg.contains('connection closed') ||
      msg.contains('503') ||
      msg.contains('502') ||
      msg.contains('500') ||
      msg.contains('429');
}

/// Converts raw exceptions into concise, user-friendly diagnostics without
/// leaking signed URLs or tokens.
String friendlyErrorMessage(Object error) {
  if (error is StreamResolutionException) {
    return switch (error.kind) {
      StreamFailureKind.unauthorized => 'Authorization required (401)',
      StreamFailureKind.forbidden => 'Access denied or link expired (403)',
      StreamFailureKind.unavailable =>
        error.statusCode == 410 ? 'Track no longer available (410)' : 'Track unavailable',
      StreamFailureKind.rateLimited => 'Rate limited (429)',
      StreamFailureKind.rangeNotSatisfiable => 'Seek range error (416)',
      StreamFailureKind.serverError =>
        'Media server error (${error.statusCode ?? 500})',
      StreamFailureKind.invalidUri => 'Invalid stream URL',
      StreamFailureKind.unsupportedFormat => 'Unsupported audio format',
      StreamFailureKind.network => 'Network unavailable',
      StreamFailureKind.timeout => 'Request timed out',
      StreamFailureKind.cancelled => 'Playback cancelled',
    };
  }
  final msg = error.toString();
  final lower = msg.toLowerCase();
  if (lower.contains('401')) return 'Authorization required (401)';
  if (lower.contains('403')) return 'HTTP 403 (Stream blocked)';
  if (lower.contains('404')) return 'HTTP 404 (Unavailable)';
  if (lower.contains('410')) return 'HTTP 410 (Gone)';
  if (lower.contains('429')) return 'Rate limited (429)';
  if (error is SocketException || lower.contains('socketexception')) {
    return 'Network unavailable';
  }
  if (error is TimeoutException || lower.contains('timeout')) {
    return 'Request timed out';
  }
  final sanitized = msg.replaceAll(RegExp(r'https?://[^\s]+'), '[url]');
  if (sanitized.length > 72) return '${sanitized.substring(0, 72)}...';
  return sanitized;
}
