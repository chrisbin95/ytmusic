import 'dart:async';
import 'dart:io';

/// Executes [action] with exponential backoff for transient network failures.
Future<T> withRetry<T>(
  Future<T> Function() action, {
  int maxAttempts = 3,
  Duration initialDelay = const Duration(milliseconds: 350),
}) async {
  var attempt = 0;
  var delay = initialDelay;

  while (true) {
    attempt++;
    try {
      return await action();
    } catch (error) {
      final retryable = _isTransientError(error);
      if (!retryable || attempt >= maxAttempts) {
        rethrow;
      }
      await Future<void>.delayed(delay);
      delay *= 2;
    }
  }
}

bool _isTransientError(Object error) {
  if (error is SocketException || error is TimeoutException) return true;
  final msg = error.toString().toLowerCase();
  return msg.contains('socketexception') ||
      msg.contains('timeout') ||
      msg.contains('connection closed') ||
      msg.contains('503') ||
      msg.contains('502') ||
      msg.contains('500') ||
      msg.contains('429');
}

/// Converts raw exceptions into concise, user-friendly diagnostics.
String friendlyErrorMessage(Object error) {
  final msg = error.toString();
  final lower = msg.toLowerCase();
  if (lower.contains('403')) return 'HTTP 403 (Stream blocked)';
  if (lower.contains('404')) return 'HTTP 404 (Unavailable)';
  if (lower.contains('429')) return 'Rate limited (429)';
  if (error is SocketException || lower.contains('socketexception')) {
    return 'Network unavailable';
  }
  if (error is TimeoutException || lower.contains('timeout')) {
    return 'Request timed out';
  }
  if (msg.length > 72) return '${msg.substring(0, 72)}...';
  return msg;
}
