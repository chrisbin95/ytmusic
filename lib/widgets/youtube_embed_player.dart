import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/app_theme.dart';

/// Official foreground YouTube IFrame embedded player backed by `webview_flutter`.
///
/// Sets `baseUrl` to `https://com.chrisbin95.ytmusic/` and enforces
/// `strict-origin-when-cross-origin` referrer headers so YouTube's embed
/// origin verification succeeds cleanly without Error 152 / 153 / -1.
class YoutubeEmbedPlayer extends StatefulWidget {
  const YoutubeEmbedPlayer({
    super.key,
    required this.videoId,
  });

  final String videoId;

  @override
  State<YoutubeEmbedPlayer> createState() => _YoutubeEmbedPlayerState();
}

class _YoutubeEmbedPlayerState extends State<YoutubeEmbedPlayer>
    with WidgetsBindingObserver {
  static const String _appOrigin = 'https://com.chrisbin95.ytmusic';
  static const String _mobileChromeUa =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  int? _errorCode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_mobileChromeUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            if (!request.isMainFrame) {
              return NavigationDecision.navigate;
            }
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            if (request.url == 'about:blank' ||
                uri.host.toLowerCase() == 'com.chrisbin95.ytmusic') {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      )
      ..addJavaScriptChannel(
        'YtPlayerChannel',
        onMessageReceived: (JavaScriptMessage message) {
          if (!mounted) return;
          final msg = message.message;
          if (msg.startsWith('error:')) {
            final code = int.tryParse(msg.substring(6).trim()) ?? -1;
            setState(() => _errorCode = code);
          }
        },
      );

    _loadVideo(widget.videoId);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(
        _controller
            .runJavaScript(
              'try{if(window._ytp&&_ytp.pauseVideo)_ytp.pauseVideo();}catch(e){}',
            )
            .catchError((_) {}),
      );
    }
  }

  @override
  void didUpdateWidget(covariant YoutubeEmbedPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      if (_errorCode != null) {
        setState(() => _errorCode = null);
      }
      _loadVideo(widget.videoId);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(
      _controller.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
    );
    super.dispose();
  }

  void _loadVideo(String rawId) {
    final safeId = Uri.encodeComponent(
      rawId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), ''),
    );
    // Keep embed host and iframe_api host aligned (www.youtube.com) so JS
    // postMessage API calls (pauseVideo / onError) share matching origins.
    final embedUrl =
        'https://www.youtube.com/embed/$safeId?enablejsapi=1&playsinline=1&autoplay=1&rel=0&modestbranding=1&origin=$_appOrigin';

    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      background-color: #000;
      overflow: hidden;
    }
    #ytplayer {
      width: 100%;
      height: 100%;
      border: 0;
    }
  </style>
</head>
<body>
  <iframe
    id="ytplayer"
    src="$embedUrl"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
    allowfullscreen>
  </iframe>
  <script src="https://www.youtube.com/iframe_api"></script>
  <script>
    function onYouTubeIframeAPIReady() {
      try {
        window._ytp = new YT.Player('ytplayer', {
          events: {
            onError: function(event) {
              if (window.YtPlayerChannel) {
                YtPlayerChannel.postMessage('error:' + event.data);
              }
            }
          }
        });
      } catch (e) {}
    }
  </script>
</body>
</html>
''';

    unawaited(_controller.loadHtmlString(html, baseUrl: '$_appOrigin/'));
  }

  @override
  Widget build(BuildContext context) {
    final code = _errorCode;
    if (code != null) {
      final isOwnerRestricted = code == 101 || code == 150;
      final subtitle = isOwnerRestricted
          ? 'The video owner disabled embedded playback on YouTube. Pick another upload or switch to Audius.'
          : 'YouTube embed error ($code). Tap Retry or try another video.';

      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
          ),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Colors.redAccent,
                    size: 26,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isOwnerRestricted
                        ? 'Embedding disabled by owner (Error $code)'
                        : 'YouTube Player Error ($code)',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: () {
                      setState(() => _errorCode = null);
                      _loadVideo(widget.videoId);
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: WebViewWidget(controller: _controller),
      ),
    );
  }
}
