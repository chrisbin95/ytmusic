import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ytmusic_app/services/media/http_stream_validator.dart';
import 'package:ytmusic_app/services/media/media_contracts.dart';

void main() {
  group('HttpStreamValidator URI & media validation', () {
    test('accepts valid HTTPS URI with 200 and audio/mpeg', () async {
      final client = MockClient((request) async {
        expect(request.headers['Range'], 'bytes=0-4095');
        return http.Response.bytes(
          List<int>.filled(512, 0xFF),
          200,
          headers: <String, String>{
            'content-type': 'audio/mpeg',
            'content-length': '512',
            'accept-ranges': 'bytes',
          },
        );
      });
      final validator = HttpStreamValidator(client: client);
      final source = await validator.validate(
        Uri.parse('https://cdn.example.com/track.mp3?token=secret'),
      );

      expect(source.mimeType, 'audio/mpeg');
      expect(source.contentLength, 512);
      expect(source.supportsRange, isTrue);
    });

    test('accepts 206 Partial Content with consistent Content-Range', () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          List<int>.filled(4096, 0xAA),
          206,
          headers: <String, String>{
            'content-type': 'audio/mp4; codecs="mp4a.40.2"',
            'content-length': '4096',
            'content-range': 'bytes 0-4095/67617982',
            'accept-ranges': 'bytes',
          },
        );
      });
      final validator = HttpStreamValidator(client: client);
      final source = await validator.validate(
        Uri.parse('https://cdn.example.com/track.m4a'),
      );

      expect(source.mimeType, 'audio/mp4');
      expect(source.codec, 'mp4a.40.2');
      expect(source.contentLength, 67617982);
      expect(source.supportsRange, isTrue);
    });

    test('allows missing optional headers on valid 200 audio stream', () async {
      final client = MockClient((request) async {
        return http.Response.bytes(List<int>.filled(256, 0x49), 200);
      });
      final validator = HttpStreamValidator(client: client);
      final source = await validator.validate(
        Uri.parse('https://cdn.example.com/stream'),
      );

      expect(source.mimeType, 'audio/mpeg');
      expect(source.contentLength, isNull);
      expect(source.supportsRange, isFalse);
    });

    test('rejects empty, hostless, and non-HTTPS URIs', () async {
      final validator = HttpStreamValidator(
        client: MockClient((_) async => http.Response('', 200)),
      );

      await expectLater(
        () => validator.validate(null),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.invalidUri),
        ),
      );
      await expectLater(
        () => validator.validate(Uri.parse('https:///no-host')),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.invalidUri),
        ),
      );
      await expectLater(
        () => validator.validate(Uri.parse('http://example.com/a.mp3')),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.invalidUri),
        ),
      );
    });

    test('rejects invalid MIME type and HTML responses', () async {
      final jsonValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response(
            '{"error":"bad"}',
            200,
            headers: <String, String>{'content-type': 'application/json'},
          ),
        ),
      );
      await expectLater(
        () => jsonValidator.validate(Uri.parse('https://cdn.example.com/a')),
        throwsA(
          isA<StreamResolutionException>().having(
            (e) => e.kind,
            'kind',
            StreamFailureKind.unsupportedFormat,
          ),
        ),
      );

      final htmlValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode('<!DOCTYPE html><html><body>Blocked</body></html>'),
            200,
          ),
        ),
      );
      await expectLater(
        () => htmlValidator.validate(Uri.parse('https://cdn.example.com/a')),
        throwsA(
          isA<StreamResolutionException>().having(
            (e) => e.kind,
            'kind',
            StreamFailureKind.unsupportedFormat,
          ),
        ),
      );
    });

    test('rejects malformed or inconsistent Content-Range', () async {
      final badRangeValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response.bytes(
            List<int>.filled(100, 1),
            206,
            headers: <String, String>{
              'content-type': 'audio/mpeg',
              'content-range': 'bytes 100-50/200',
            },
          ),
        ),
      );
      await expectLater(
        () => badRangeValidator
            .validate(Uri.parse('https://cdn.example.com/a.mp3')),
        throwsA(
          isA<StreamResolutionException>().having(
            (e) => e.kind,
            'kind',
            StreamFailureKind.rangeNotSatisfiable,
          ),
        ),
      );

      final mismatchValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response.bytes(
            List<int>.filled(100, 1),
            206,
            headers: <String, String>{
              'content-type': 'audio/mpeg',
              'content-length': '100',
              'content-range': 'bytes 0-4095/10000',
            },
          ),
        ),
      );
      await expectLater(
        () => mismatchValidator
            .validate(Uri.parse('https://cdn.example.com/a.mp3')),
        throwsA(
          isA<StreamResolutionException>().having(
            (e) => e.kind,
            'kind',
            StreamFailureKind.rangeNotSatisfiable,
          ),
        ),
      );
    });
  });

  group('HttpStreamValidator HTTP status, timeout & cancellation', () {
    test('classifies 401, 403, 404, 410, 416, 429 Retry-After, and 5xx',
        () async {
      Future<StreamResolutionException> runStatus(
        int code, {
        Map<String, String> headers = const <String, String>{},
      }) async {
        final validator = HttpStreamValidator(
          client: MockClient((_) async => http.Response('', code, headers: headers)),
        );
        try {
          await validator.validate(Uri.parse('https://cdn.example.com/a.mp3'));
          fail('Expected StreamResolutionException for HTTP $code');
        } on StreamResolutionException catch (e) {
          return e;
        }
      }

      expect((await runStatus(401)).kind, StreamFailureKind.unauthorized);
      expect((await runStatus(403)).kind, StreamFailureKind.forbidden);
      expect((await runStatus(404)).kind, StreamFailureKind.unavailable);
      expect((await runStatus(410)).kind, StreamFailureKind.unavailable);
      expect((await runStatus(416)).kind, StreamFailureKind.rangeNotSatisfiable);

      final e429 = await runStatus(
        429,
        headers: const <String, String>{'retry-after': '12'},
      );
      expect(e429.kind, StreamFailureKind.rateLimited);
      expect(e429.retryAfter, const Duration(seconds: 12));
      expect(e429.isTransient, isTrue);

      final e503 = await runStatus(503);
      expect(e503.kind, StreamFailureKind.serverError);
      expect(e503.isTransient, isTrue);
    });

    test('handles timeout and cooperative cancellation', () async {
      final slowClient = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('', 200);
      });
      final timeoutValidator = HttpStreamValidator(
        client: slowClient,
        requestTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        () => timeoutValidator
            .validate(Uri.parse('https://cdn.example.com/slow.mp3')),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.timeout),
        ),
      );

      final token = CancellationToken();
      final cancelValidator = HttpStreamValidator(
        client: slowClient,
        requestTimeout: const Duration(seconds: 5),
      );
      scheduleMicrotask(token.cancel);

      await expectLater(
        () => cancelValidator.validate(
          Uri.parse('https://cdn.example.com/cancel.mp3'),
          cancellationToken: token,
        ),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.cancelled),
        ),
      );
    });

    test('redactUriForLog strips signed query parameters', () {
      final redacted = redactUriForLog(
        Uri.parse('https://r2.example.com/track.mp3?X-Amz-Signature=secret123'),
      );
      expect(redacted, 'https://r2.example.com/track.mp3');
      expect(redacted.contains('secret123'), isFalse);
    });

    test('rejects unsafe http:// or hostless redirect destinations', () async {
      final httpRedirectValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response(
            '',
            307,
            headers: const <String, String>{
              'location': 'http://insecure.example.com/audio.mp3',
            },
          ),
        ),
      );
      await expectLater(
        () => httpRedirectValidator
            .validate(Uri.parse('https://creatornode.audius.co/stream/1')),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.invalidUri),
        ),
      );

      final hostlessRedirectValidator = HttpStreamValidator(
        client: MockClient(
          (_) async => http.Response(
            '',
            302,
            headers: const <String, String>{'location': 'https:///no-host'},
          ),
        ),
      );
      await expectLater(
        () => hostlessRedirectValidator
            .validate(Uri.parse('https://creatornode.audius.co/stream/2')),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.invalidUri),
        ),
      );
    });
  });
}
