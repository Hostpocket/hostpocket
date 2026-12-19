import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../core/telemetry.dart';
import '../core/update_check.dart';
import '../ui/tether_style.dart';

/// One-tap anonymous feedback: a mood + optional note → the stats dashboard.
/// No device id, no account; only what the user typed, the app version and
/// the platform. "Report on GitHub" is there for anyone who wants a reply.
Future<void> showFeedbackSheet(BuildContext context) {
  Telemetry.featureAction('feedback', 'open');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => const _FeedbackSheet(),
  );
}

class _FeedbackSheet extends StatefulWidget {
  const _FeedbackSheet();
  @override
  State<_FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<_FeedbackSheet> {
  static const _endpoint = 'https://hostpocket-stats.vercel.app/api/feedback';
  static const _issues =
      'https://github.com/ggaryaman12/tether/issues/new?labels=feedback';
  final _text = TextEditingController();
  String? _mood;
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_mood == null && _text.text.trim().isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final r = await http
          .post(Uri.parse(_endpoint),
              headers: {'Content-Type': 'text/plain'},
              body: jsonEncode({
                'mood': _mood,
                'text': _text.text.trim(),
                'version': kTetherVersion,
                'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
              }))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) throw Exception('status ${r.statusCode}');
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't send — check your connection.");
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _moodChip(String key, String emoji, String label) {
    final on = _mood == key;
    return ChoiceChip(
      selected: on,
      onSelected: (_) => setState(() => _mood = on ? null : key),
      label: Text('$emoji  $label'),
      labelStyle: T.bodyInk.copyWith(fontSize: 13),
      backgroundColor: T.surfaceRaised,
      selectedColor: T.signal.withValues(alpha: 0.22),
      side: BorderSide.none,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewInsetsOf(context).bottom;
    // Scrollable so the form never overflows when the keyboard takes half a
    // small or landscape screen.
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 20, 24, 24 + pad),
      child: _sent
          ? Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_rounded, color: T.signal, size: 40),
              const SizedBox(height: 12),
              Text('Thank you — it went straight to the maker.',
                  style: T.bodyInk, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('CLOSE')),
            ])
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('HOW IS HOSTPOCKET FOR YOU?', style: T.label),
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  _moodChip('love', '😍', 'Love it'),
                  _moodChip('ok', '🙂', 'Okay'),
                  _moodChip('broken', '😣', 'Something broke'),
                ]),
                const SizedBox(height: 14),
                TextField(
                  controller: _text,
                  maxLength: 500,
                  minLines: 3,
                  maxLines: 6,
                  style: T.bodyInk,
                  decoration: const InputDecoration(
                    hintText:
                        'What should we fix or add? (anonymous — no account, '
                        'no device id)',
                  ),
                ),
                if (_error != null)
                  Text(_error!, style: T.body.copyWith(color: T.danger)),
                const SizedBox(height: 8),
                Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                  TextButton(
                    onPressed: () {
                      Telemetry.featureAction('feedback', 'github');
                      launchUrl(Uri.parse(_issues),
                          mode: LaunchMode.externalApplication);
                    },
                    child: const Text('REPORT ON GITHUB'),
                  ),
                  FilledButton(
                    onPressed: _sending ? null : _send,
                    child: Text(_sending ? 'SENDING…' : 'SEND'),
                  ),
                ]),
              ],
            ),
    );
  }
}
