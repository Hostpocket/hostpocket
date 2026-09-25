// Servers module — Code app: embeds an on-server code-server (VS Code in the
// browser) in a window via the OS WebKit. Compute (builds, language servers)
// runs on the server; only rendering happens here, and only while this window
// is open — closing it disposes the webview, so idle cost is zero.

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/tether_style.dart';
import 'app_kit.dart';

class CodeApp extends StatefulWidget {
  const CodeApp({super.key, required this.url});

  /// code-server URL for this server (null/empty → prompt to set one).
  final String? url;

  @override
  State<CodeApp> createState() => _CodeAppState();
}

class _CodeAppState extends State<CodeApp> {
  InAppWebViewController? _controller;
  double _progress = 0;

  bool get _hasUrl => (widget.url ?? '').trim().isNotEmpty;

  /// Platforms that ship a flutter_inappwebview implementation. Web is covered
  /// (flutter_inappwebview_web); Linux is not (no endorsed impl in 6.x), so we
  /// open code-server in the system browser there instead of crashing. Uses
  /// defaultTargetPlatform so this file stays web-safe (no dart:io import).
  bool get _embeddedWebviewSupported {
    if (kIsWeb) return true;
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.android:
      case TargetPlatform.iOS:
        return true;
      default:
        return false; // Linux / Fuchsia
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasUrl) {
      return const AppState(
        icon: Icons.code_rounded,
        title: 'No code-server set',
        subtitle:
            'Edit this server (pencil in "Your Servers") and add a code-server '
            'URL, e.g. https://your-box/code. It opens here, running on the server.',
      );
    }
    final url = widget.url!.trim();
    if (!_embeddedWebviewSupported) return _browserFallback(url);
    return Column(
      children: [
        _toolbar(url),
        if (_progress > 0 && _progress < 1)
          LinearProgressIndicator(
              value: _progress,
              minHeight: 2,
              color: T.signal,
              backgroundColor: Colors.transparent),
        Expanded(
          child: InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(url)),
            initialSettings: InAppWebViewSettings(
              transparentBackground: true,
              javaScriptEnabled: true,
              // code-server needs cookies/service workers.
              cacheEnabled: true,
            ),
            onWebViewCreated: (c) => _controller = c,
            onProgressChanged: (_, p) {
              if (mounted) setState(() => _progress = p / 100);
            },
          ),
        ),
      ],
    );
  }

  // Linux: no embedded webview available, so present a clean launcher that
  // opens code-server in the default browser. The feature stays usable — the
  // editor still runs on the server, only the view is external.
  Widget _browserFallback(String url) {
    return AppState(
      icon: Icons.open_in_browser_rounded,
      title: 'Open code-server in your browser',
      subtitle:
          'On Linux the editor opens in your default browser. It runs on the '
          'server — only the view is external.',
      action: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: T.signal.withValues(alpha: 0.14),
              borderRadius: T.br,
              border: Border.all(color: T.signal.withValues(alpha: 0.5)),
            ),
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri.parse(url),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new_rounded,
                  size: 16, color: T.signal),
              label: Text('Open in browser',
                  style: T.label.copyWith(color: T.signal, letterSpacing: 0.5)),
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(url,
              style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
        ],
      ),
    );
  }

  Widget _toolbar(String url) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Row(children: [
        IconButton(
          tooltip: 'Reload',
          iconSize: 16,
          color: T.inkDim,
          onPressed: () => _controller?.reload(),
          icon: const Icon(Icons.refresh_rounded),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T.mono.copyWith(fontSize: 12, color: T.inkDim, letterSpacing: 0)),
        ),
        IconButton(
          tooltip: 'Open in browser',
          iconSize: 15,
          color: T.inkDim,
          onPressed: () =>
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new_rounded),
        ),
      ]),
    );
  }
}
