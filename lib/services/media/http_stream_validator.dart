import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'media_contracts.dart';

/// Strips query parameters and fragments from [uri] so signed URLs, tokens,
/// and credentials are never leaked in logs or error messages.
String redactUriForLog(Uri uri) {
  if (!uri.hasScheme && uri.host.isEmpty) return '<invalid-uri>';
  return '${uri.scheme}://${uri.host}${uri.path}';
}

/// Validates authorized audio stream URIs via bounded `GET Range` requests,
/// MIME/codec checks, `Content-Range` consistency, and HTTP status mapping.
class HttpStreamValidator {
  HttpStreamValidator({
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 6),
    this.probeEndByte = 4095,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration requestTimeout;
  final int probeEndByte;

  static const Set<String> _supportedAudioMimes = <String>{
    'audio/mpeg',
    'audio/mp3',
    'audio/mp4',
    'audio/aac',
    'audio/x-m4a',
    'audio/m4a',
    'audio/ogg',
    'audio/opus',
    'audio/webm',
    'audio/flac',
    'audio/wav',
    'audio/x-wav',
    'application/ogg',
    'application/vnd.apple.mpegurl',
    'application/x-mpegurl',
  };

  /// Validates [uri] syntax synchronously before any network I/O.
  Uri validateUri(Uri? uri) {
    if (uri == null || uri.toString().trim().isEmpty) {
      throw const StreamResolutionException(
        kind: StreamFailureKind.invalidUri,
        message: 'Stream URI is empty',
      );
    }
    if (!uri.hasScheme || uri.scheme.toLowerCase() != 'https') {
      throw StreamResolutionException(
        kind: StreamFailureKind.invalidUri,
        message: 'Unsupported URI scheme: ${uri.scheme}',
      );
    }
    if (uri.host.trim().isEmpty) {
      throw const StreamResolutionException(
        kind: StreamFailureKind.invalidUri,
        message: 'Stream URI has no host',
      );
    }
    return uri;
  }

  /// Probes [uri] (following up to [maxRedirects] HTTPS-validated redirects in
  /// a single pass) with a bounded `GET` + `Range` request and returns a
  /// [ValidatedAudioSource]. Does not download the full track.
  Future<ValidatedAudioSource> validate(
    Uri? uri, {
    Map<String, String> headers = const <String, String>{},
    DateTime? expiresAt,
    int maxRedirects = 4,
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    var currentUri = validateUri(uri);

    late http.StreamedResponse response;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      cancellationToken?.throwIfCancelled();
      currentUri = validateUri(currentUri);

      final request = http.Request('GET', currentUri)
        ..followRedirects = false;
      request.headers.addAll(headers);
      request.headers['Range'] = 'bytes=0-$probeEndByte';

      try {
        final sendFuture = _client.send(request).timeout(requestTimeout);
        response = await _raceCancellation(sendFuture, cancellationToken);
      } on StreamResolutionException {
        rethrow;
      } on TimeoutException {
        throw const StreamResolutionException(
          kind: StreamFailureKind.timeout,
          message: 'Stream validation timed out',
        );
      } on SocketException {
        throw const StreamResolutionException(
          kind: StreamFailureKind.network,
          message: 'Network unavailable during stream validation',
        );
      } on http.ClientException catch (e) {
        throw StreamResolutionException(
          kind: StreamFailureKind.network,
          message: 'HTTP client error: ${e.message}',
        );
      }

      cancellationToken?.throwIfCancelled();

      final hopStatus = response.statusCode;
      if (hopStatus >= 300 && hopStatus < 400) {
        final location = response.headers['location']?.trim();
        unawaited(response.stream.drain<void>().catchError((_) {}));
        if (location == null || location.isEmpty) {
          throw StreamResolutionException(
            kind: StreamFailureKind.unavailable,
            statusCode: hopStatus,
            message: 'Redirect response missing location header',
          );
        }
        if (hop == maxRedirects) {
          throw const StreamResolutionException(
            kind: StreamFailureKind.unavailable,
            message: 'Exceeded maximum stream redirects',
          );
        }
        currentUri = validateUri(currentUri.resolve(location));
        continue;
      }

      break;
    }

    final validUri = currentUri;
    final status = response.statusCode;
    if (status != 200 && status != 206) {
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw classifyHttpStatus(
        status,
        retryAfterHeader: response.headers['retry-after'],
      );
    }

    // Parse Content-Type and optional codec parameter.
    final rawContentType = response.headers['content-type']?.trim() ?? '';
    final parsedMime = _parseMimeAndCodec(rawContentType);

    if (parsedMime.mimeType.isNotEmpty &&
        !_isSupportedAudioMime(parsedMime.mimeType)) {
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw StreamResolutionException(
        kind: StreamFailureKind.unsupportedFormat,
        statusCode: status,
        message: 'Unsupported content type: ${parsedMime.mimeType}',
      );
    }

    // Parse optional Content-Length.
    final rawContentLength = response.headers['content-length'];
    int? parsedContentLength;
    if (rawContentLength != null && rawContentLength.trim().isNotEmpty) {
      parsedContentLength = int.tryParse(rawContentLength.trim());
      if (parsedContentLength == null || parsedContentLength < 0) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        throw const StreamResolutionException(
          kind: StreamFailureKind.unsupportedFormat,
          message: 'Invalid Content-Length header',
        );
      }
    }

    // Validate Content-Range on 206 Partial Content.
    var supportsRange =
        (response.headers['accept-ranges']?.toLowerCase() == 'bytes') ||
            status == 206;
    int? totalContentLength = status == 200 ? parsedContentLength : null;

    if (status == 206) {
      final rawRange = response.headers['content-range'];
      if (rawRange != null && rawRange.trim().isNotEmpty) {
        final range = _parseContentRange(rawRange);
        if (range == null) {
          unawaited(response.stream.drain<void>().catchError((_) {}));
          throw const StreamResolutionException(
            kind: StreamFailureKind.rangeNotSatisfiable,
            statusCode: 206,
            message: 'Malformed Content-Range header',
          );
        }
        final expectedSliceLength = range.end - range.start + 1;
        if (parsedContentLength != null &&
            parsedContentLength != expectedSliceLength) {
          unawaited(response.stream.drain<void>().catchError((_) {}));
          throw const StreamResolutionException(
            kind: StreamFailureKind.rangeNotSatisfiable,
            statusCode: 206,
            message: 'Inconsistent Content-Length vs Content-Range',
          );
        }
        totalContentLength = range.total;
      }
    }

    // Read a small sample (up to 4 KB) to confirm non-empty body and reject HTML.
    final sample = <int>[];
    try {
      final streamFuture = () async {
        await for (final chunk in response.stream) {
          sample.addAll(chunk);
          if (sample.length >= 4096) break;
        }
      }()
          .timeout(requestTimeout);
      await _raceCancellation(streamFuture, cancellationToken);
    } on StreamResolutionException {
      rethrow;
    } on TimeoutException {
      throw const StreamResolutionException(
        kind: StreamFailureKind.timeout,
        message: 'Timed out reading stream probe bytes',
      );
    }

    if (sample.isEmpty) {
      throw StreamResolutionException(
        kind: StreamFailureKind.unavailable,
        statusCode: status,
        message: 'Stream returned empty response body',
      );
    }

    if (_looksLikeHtml(sample)) {
      throw StreamResolutionException(
        kind: StreamFailureKind.unsupportedFormat,
        statusCode: status,
        message: 'Stream returned HTML instead of audio data',
      );
    }

    return ValidatedAudioSource(
      url: validUri,
      mimeType: parsedMime.mimeType.isNotEmpty
          ? parsedMime.mimeType
          : 'audio/mpeg',
      codec: parsedMime.codec,
      contentLength: totalContentLength,
      supportsRange: supportsRange,
      expiresAt: expiresAt,
      headers: headers,
    );
  }

  /// Classifies non-2xx HTTP status codes into typed [StreamResolutionException]s.
  static StreamResolutionException classifyHttpStatus(
    int statusCode, {
    String? retryAfterHeader,
  }) {
    final retryAfter = parseRetryAfter(retryAfterHeader);
    return switch (statusCode) {
      401 => const StreamResolutionException(
          kind: StreamFailureKind.unauthorized,
          statusCode: 401,
          message: 'Authorization required',
        ),
      403 => const StreamResolutionException(
          kind: StreamFailureKind.forbidden,
          statusCode: 403,
          message: 'Access forbidden or stream URL expired',
        ),
      404 || 410 => StreamResolutionException(
          kind: StreamFailureKind.unavailable,
          statusCode: statusCode,
          message: statusCode == 410
              ? 'Stream is no longer available (410 Gone)'
              : 'Stream not found (404)',
        ),
      416 => const StreamResolutionException(
          kind: StreamFailureKind.rangeNotSatisfiable,
          statusCode: 416,
          message: 'Requested byte range not satisfiable',
        ),
      429 => StreamResolutionException(
          kind: StreamFailureKind.rateLimited,
          statusCode: 429,
          retryAfter: retryAfter,
          message: 'Rate limited by media server',
        ),
      >= 500 && < 600 => StreamResolutionException(
          kind: StreamFailureKind.serverError,
          statusCode: statusCode,
          retryAfter: retryAfter,
          message: 'Media server error ($statusCode)',
        ),
      _ => StreamResolutionException(
          kind: StreamFailureKind.unavailable,
          statusCode: statusCode,
          message: 'Unexpected HTTP status ($statusCode)',
        ),
    };
  }

  /// Parses HTTP `Retry-After` (delta-seconds or HTTP-date).
  static Duration? parseRetryAfter(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds);
    }
    try {
      final target = HttpDate.parse(trimmed);
      final diff = target.difference(DateTime.now().toUtc());
      return diff.isNegative ? Duration.zero : diff;
    } catch (_) {
      return null;
    }
  }

  static bool _isSupportedAudioMime(String mime) {
    final lower = mime.toLowerCase();
    if (_supportedAudioMimes.contains(lower)) return true;
    if (lower.startsWith('audio/')) return true;
    return false;
  }

  static ({String mimeType, String? codec}) _parseMimeAndCodec(String raw) {
    if (raw.isEmpty) return (mimeType: '', codec: null);
    final parts = raw.split(';');
    final mime = parts.first.trim().toLowerCase();
    String? codec;
    for (final part in parts.skip(1)) {
      final trimmed = part.trim();
      if (trimmed.toLowerCase().startsWith('codecs=')) {
        codec = trimmed.substring(7).replaceAll('"', '').trim();
        break;
      }
    }
    return (mimeType: mime, codec: codec);
  }

  static ({int start, int end, int? total})? _parseContentRange(String raw) {
    final match = RegExp(
      r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final totalRaw = match.group(3)!;
    final total = totalRaw == '*' ? null : int.tryParse(totalRaw);
    if (start == null || end == null || start < 0 || end < start) {
      return null;
    }
    if (total != null && total <= end) {
      return null;
    }
    return (start: start, end: end, total: total);
  }

  static bool _looksLikeHtml(List<int> bytes) {
    final prefix = utf8
        .decode(bytes.take(64).toList(), allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    return prefix.startsWith('<!doctype html') ||
        prefix.startsWith('<html') ||
        prefix.startsWith('<head') ||
        prefix.startsWith('<body');
  }

  Future<T> _raceCancellation<T>(
    Future<T> future,
    CancellationToken? token,
  ) {
    if (token == null) return future;
    token.throwIfCancelled();
    final completer = Completer<T>();
    void onCancel() {
      if (!completer.isCompleted) {
        completer.completeError(
          const StreamResolutionException(
            kind: StreamFailureKind.cancelled,
            message: 'Operation cancelled',
          ),
        );
      }
    }

    token.addListener(onCancel);
    future.then(
      (value) {
        token.removeListener(onCancel);
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        token.removeListener(onCancel);
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    return completer.future;
  }
}
