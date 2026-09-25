// Servers module — AI ops assist. Gathers a READ-ONLY diagnostics bundle from
// the box (uptime/load/mem/disk/top/recent errors) and, if an LLM endpoint is
// configured, asks it to explain. Fully generic: any OpenAI-compatible or
// Ollama endpoint + model; the API key lives in the OS keychain. With no
// endpoint set it still shows the raw diagnostics. Never runs commands it
// suggests — read-only by construction.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../ui/tether_style.dart';
import '../ops/server_config.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class AiAssistApp extends StatefulWidget {
  const AiAssistApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<AiAssistApp> createState() => _AiAssistAppState();
}

class _AiAssistAppState extends State<AiAssistApp> {
  static const _storage = FlutterSecureStorage();
  static const _keyRef = 'tether.ai.key';

  final _askCtl = TextEditingController();
  String _digest = '';
  String _answer = '';
  bool _busy = false;
  bool _showConfig = false;

  String? get _endpoint => ServerConfig.instance.getString('', 'ai.endpoint');
  String? get _model => ServerConfig.instance.getString('', 'ai.model');

  @override
  void initState() {
    super.initState();
    ServerConfig.instance.load().then((_) {
      if (mounted) setState(() => _showConfig = (_endpoint ?? '').isEmpty);
    });
  }

  @override
  void dispose() {
    _askCtl.dispose();
    super.dispose();
  }

  /// One read-only round trip — generic tools present on most Linux boxes.
  Future<String> _gatherDiagnostics() async {
    const cmd = '''
echo "### uptime/load"; uptime 2>/dev/null
echo "### memory"; free -h 2>/dev/null || true
echo "### disk"; df -hP 2>/dev/null | head -20
echo "### top processes"; (top -bn1 2>/dev/null | head -20) || ps aux --sort=-%cpu 2>/dev/null | head -15
echo "### recent errors"; (journalctl -p err -n 30 --no-pager 2>/dev/null) || true
''';
    try {
      final out = await widget.connection.run(cmd);
      // Redact obvious secrets, cap size.
      var d = out.replaceAllMapped(
          RegExp(r'(token|secret|password|api[_-]?key|bearer)\s*[:=]\s*\S+',
              caseSensitive: false),
          (m) => '${m.group(1)}=[redacted]');
      if (d.length > 12000) d = '${d.substring(0, 12000)}\n…[truncated]';
      return d;
    } catch (e) {
      return '[could not gather diagnostics: $e]';
    }
  }

  Future<void> _ask() async {
    final question = _askCtl.text.trim().isEmpty
        ? 'Explain the current health of this server and flag anything concerning.'
        : _askCtl.text.trim();
    setState(() {
      _busy = true;
      _answer = '';
    });
    final digest = await _gatherDiagnostics();
    if (!mounted) return;
    setState(() => _digest = digest);

    final endpoint = _endpoint ?? '';
    if (endpoint.isEmpty) {
      setState(() {
        _busy = false;
        _showConfig = true;
      });
      return;
    }
    try {
      final key = await _storage.read(key: _keyRef);
      final answer = await _callLlm(endpoint, _model ?? '', key, question, digest);
      if (!mounted) return;
      setState(() {
        _answer = answer;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _answer = 'AI request failed: $e';
        _busy = false;
      });
    }
  }

  Future<String> _callLlm(String endpoint, String model, String? key,
      String question, String digest) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(endpoint));
      req.headers.set('content-type', 'application/json');
      if (key != null && key.isNotEmpty) {
        req.headers.set('authorization', 'Bearer $key');
      }
      req.add(utf8.encode(jsonEncode({
        'model': model,
        'stream': false,
        'messages': [
          {
            'role': 'system',
            'content':
                'You are a senior DevOps assistant. Use ONLY the diagnostics provided. Be concise and specific. Never invent facts. If you suggest a command, present it but do not claim to have run it.'
          },
          {'role': 'user', 'content': '$question\n\nDIAGNOSTICS:\n$digest'},
        ],
      })));
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode >= 400) {
        return 'Endpoint returned ${resp.statusCode}: ${body.substring(0, body.length.clamp(0, 300))}';
      }
      final data = jsonDecode(body);
      // OpenAI-compatible: choices[0].message.content ; Ollama: message.content
      if (data is Map) {
        final choices = data['choices'];
        if (choices is List && choices.isNotEmpty) {
          final m = choices.first['message'];
          if (m is Map && m['content'] != null) return m['content'].toString();
        }
        final msg = data['message'];
        if (msg is Map && msg['content'] != null) return msg['content'].toString();
        if (data['response'] != null) return data['response'].toString();
      }
      return body;
    } finally {
      client.close();
    }
  }

  Future<void> _configDialog() async {
    final epCtl = TextEditingController(text: _endpoint ?? '');
    final modelCtl = TextEditingController(text: _model ?? '');
    final keyCtl = TextEditingController(text: await _storage.read(key: _keyRef) ?? '');
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('AI endpoint'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: epCtl,
              style: T.mono.copyWith(fontSize: 12),
              decoration: const InputDecoration(
                labelText: 'Endpoint URL',
                hintText: 'https://api.openai.com/v1/chat/completions',
                helperText: 'Any OpenAI-compatible or Ollama chat endpoint.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: modelCtl,
              style: T.bodyInk,
              decoration: const InputDecoration(
                  labelText: 'Model', hintText: 'gpt-4o-mini / llama3.1 …'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keyCtl,
              obscureText: true,
              style: T.bodyInk,
              decoration: const InputDecoration(
                  labelText: 'API key (optional)',
                  helperText: 'Stored in your OS keychain, never in plain prefs.'),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (saved != true) return;
    await ServerConfig.instance.put('', 'ai.endpoint', epCtl.text.trim());
    await ServerConfig.instance.put('', 'ai.model', modelCtl.text.trim());
    if (keyCtl.text.trim().isEmpty) {
      await _storage.delete(key: _keyRef);
    } else {
      await _storage.write(key: _keyRef, value: keyCtl.text.trim());
    }
    if (mounted) setState(() => _showConfig = (_endpoint ?? '').isEmpty);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Row(children: [
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _askCtl,
                  style: T.bodyInk.copyWith(fontSize: 13),
                  onSubmitted: (_) => _busy ? null : _ask(),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Ask about this server (or leave blank for a health check)',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _ask,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: T.bg))
                  : const Icon(Icons.auto_awesome_rounded, size: 16),
              label: const Text('Ask'),
            ),
            IconButton(
              tooltip: 'AI endpoint',
              color: T.inkFaint,
              onPressed: _configDialog,
              icon: const Icon(Icons.settings_rounded, size: 18),
            ),
          ]),
        ),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _body() {
    if (_answer.isEmpty && _digest.isEmpty) {
      return AppState(
        icon: Icons.auto_awesome_rounded,
        title: 'AI ops assist',
        subtitle: _showConfig
            ? 'Set an AI endpoint to get explanations. Diagnostics work without it.'
            : 'Ask a question or run a health check — it reads the box (read-only) and explains.',
        action: _showConfig
            ? FilledButton(
                onPressed: _configDialog,
                child: const Text('Configure AI'))
            : null,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (_answer.isNotEmpty) ...[
          const SectionLabel('Answer'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: T.signal.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: T.signal.withValues(alpha: 0.25)),
            ),
            child: SelectableText(_answer,
                style: T.bodyInk.copyWith(fontSize: 14, height: 1.5)),
          ),
          const SizedBox(height: 16),
        ],
        const SectionLabel('Diagnostics (read-only)'),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0A0D),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: T.line),
          ),
          child: SelectableText(_digest,
              style: T.mono.copyWith(fontSize: 11, color: T.inkDim, height: 1.45)),
        ),
      ],
    );
  }
}
