import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytmusic_app/services/cache_manager.dart';
import 'package:ytmusic_app/services/media/media_contracts.dart';
import 'package:ytmusic_app/services/retry_helper.dart';

void main() {
  group('Retry helper & backoff', () {
    test('retries transient failures with exponential backoff and max attempts',
        () async {
      var attempts = 0;
      final recordedDelays = <Duration>[];

      await expectLater(
        () => withRetry<void>(
          () async {
            attempts++;
            throw const StreamResolutionException(
              kind: StreamFailureKind.serverError,
              statusCode: 503,
              message: 'Unavailable',
            );
          },
          maxAttempts: 3,
          initialDelay: const Duration(milliseconds: 100),
          maxDelay: const Duration(milliseconds: 500),
          jitterFactor: 0.0,
          sleep: (d) async => recordedDelays.add(d),
        ),
        throwsA(isA<StreamResolutionException>()),
      );

      expect(attempts, 3);
      expect(recordedDelays, const <Duration>[
        Duration(milliseconds: 100),
        Duration(milliseconds: 200),
      ]);
    });

    test('applies random jitter and respects Retry-After', () {
      final rng = Random(42);
      final jittered = computeRetryDelay(
        baseDelay: const Duration(milliseconds: 1000),
        jitterFactor: 0.25,
        random: rng,
      );
      expect(jittered.inMilliseconds, inInclusiveRange(750, 1250));

      final retryAfterDelay = computeRetryDelay(
        baseDelay: const Duration(milliseconds: 200),
        maxDelay: const Duration(seconds: 5),
        retryAfter: const Duration(seconds: 3),
      );
      expect(retryAfterDelay, const Duration(seconds: 3));
    });

    test('does not retry permanent errors (401, 403, 404, 410, 416)', () async {
      for (final kind in const <StreamFailureKind>[
        StreamFailureKind.unauthorized,
        StreamFailureKind.forbidden,
        StreamFailureKind.unavailable,
        StreamFailureKind.rangeNotSatisfiable,
        StreamFailureKind.invalidUri,
        StreamFailureKind.unsupportedFormat,
      ]) {
        var attempts = 0;
        await expectLater(
          () => withRetry<void>(
            () async {
              attempts++;
              throw StreamResolutionException(kind: kind, message: 'Permanent');
            },
            maxAttempts: 4,
            sleep: (_) async {},
          ),
          throwsA(isA<StreamResolutionException>()),
        );
        expect(attempts, 1, reason: 'Expected no retries for $kind');
      }
    });

    test('stops retrying immediately when cancelled', () async {
      final token = CancellationToken();
      var attempts = 0;

      await expectLater(
        () => withRetry<void>(
          () async {
            attempts++;
            token.cancel();
            throw const StreamResolutionException(
              kind: StreamFailureKind.network,
              message: 'Offline',
            );
          },
          maxAttempts: 3,
          cancellationToken: token,
          sleep: (_) async {},
        ),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.cancelled),
        ),
      );

      expect(attempts, 1);
    });
  });

  group('AudioCacheManager compliance preparation', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ytmusic_cache_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('rejects incomplete downloads and Content-Length mismatches',
        () async {
      final target = await AudioCacheManager.getCacheFileForTrack(
        'track_1',
        baseDirectory: tempRoot,
      );
      final part = File('${target.path}.part');

      // Too small (< 16 KB)
      await part.writeAsBytes(List<int>.filled(1024, 1));
      final promotedSmall = await AudioCacheManager.promoteTempFile(part, target);
      expect(promotedSmall, isFalse);
      expect(await part.exists(), isFalse);
      expect(await target.exists(), isFalse);

      // Content-Length mismatch
      await part.writeAsBytes(List<int>.filled(20000, 1));
      final promotedMismatch = await AudioCacheManager.promoteTempFile(
        part,
        target,
        expectedBytes: 50000,
      );
      expect(promotedMismatch, isFalse);
      expect(await part.exists(), isFalse);
      expect(await target.exists(), isFalse);

      // Valid complete file
      await part.writeAsBytes(List<int>.filled(20000, 1));
      final promotedOk = await AudioCacheManager.promoteTempFile(
        part,
        target,
        expectedBytes: 20000,
      );
      expect(promotedOk, isTrue);
      expect(
        await AudioCacheManager.isCacheFileValid(target, expectedBytes: 20000),
        isTrue,
      );
    });

    test('cleans up temporary files, sidecars, and session cache', () async {
      final target = await AudioCacheManager.getCacheFileForTrack(
        'track_2',
        baseDirectory: tempRoot,
      );
      final part = File('${target.path}.part');
      final mime = File('${target.path}.mime');

      await target.writeAsBytes(List<int>.filled(20000, 2));
      await part.writeAsBytes(List<int>.filled(500, 2));
      await mime.writeAsString('audio/mpeg');

      await AudioCacheManager.cleanupSidecarsForTrack(
        'track_2',
        baseDirectory: tempRoot,
      );
      expect(await part.exists(), isFalse);
      expect(await mime.exists(), isFalse);
      expect(await target.exists(), isTrue);

      await AudioCacheManager.purgeSessionCache(baseDirectory: tempRoot);
      expect(await target.exists(), isFalse);
    });
  });
}
