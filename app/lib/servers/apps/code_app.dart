// Servers module — Code app: embeds an on-server code-server (VS Code in the
// browser) in a window via the OS WebKit. Compute (builds, language servers)
// runs on the server; only rendering happens here, and only while this window
// is open — closing it disposes the webview, so idle cost is zero.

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
