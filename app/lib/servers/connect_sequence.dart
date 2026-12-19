// Servers module — the animated connect ("boot") sequence: staged [ OK ] steps
// tied to the real ServerConnection phase, over the server's wallpaper. On
// failure the current step turns red with the error and retry/back actions.

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'ssh/ssh_connection.dart';

class ConnectSequence extends StatelessWidget {
  const ConnectSequence({
    super.key,
    required this.label,
    required this.target,
    required this.phase,
    required this.failed,
    required this.error,
    required this.onRetry,
    required this.onCancel,
  });

  final String label;
  final String target;
  final ConnectPhase phase;
  final bool failed;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onCancel;

  static const _steps = [
    'Connecting',
    'Resolving server',
    'Establishing SSH connection',
    'Authenticating',
    'Checking server environment',
    'Loading filesystem',
  ];

  int get _doneThrough => switch (phase) {
        ConnectPhase.resolving => 0,
        ConnectPhase.socket => 2,
        ConnectPhase.handshake => 2,
        ConnectPhase.auth => 3,
        ConnectPhase.environment => 5,
        ConnectPhase.ready => 6,
      };

  @override
  Widget build(BuildContext context) {
    final current = _doneThrough;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('HOSTPOCKET · SERVERS', style: T.label.copyWith(letterSpacing: 3)),
            const SizedBox(height: 16),
            Text('Connecting to $label',
                textAlign: TextAlign.center,
                style: T.display(context, size: 30)),
            const SizedBox(height: 8),
            Text(target,
                style: T.mono.copyWith(fontSize: 12, color: T.inkDim, letterSpacing: 1)),
            const SizedBox(height: 34),
            for (var i = 0; i < _steps.length; i++)
              _stepRow(i, current),
            const SizedBox(height: 26),
            if (failed)
              _errorBlock(context)
            else
              Text(
                phase == ConnectPhase.ready
                    ? 'Ready'
                    : 'Initializing environment…',
                style: T.body.copyWith(fontSize: 12, color: T.inkFaint),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stepRow(int i, int current) {
    final done = i < current;
    final isCurrent = i == current;
    final failedHere = failed && isCurrent;

    Widget marker;
    if (failedHere) {
      marker = const Text('[FAIL]',
          style: TextStyle(color: T.danger, fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'], fontSize: 12));
    } else if (done) {
      marker = const Text('[ OK ]',
          style: TextStyle(color: T.signal, fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'], fontSize: 12));
    } else if (isCurrent) {
      marker = const SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(strokeWidth: 1.6, color: T.amber),
      );
    } else {
      marker = const Text('[    ]',
          style: TextStyle(color: T.inkFaint, fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'], fontSize: 12));
    }

    final color = failedHere
        ? T.danger
        : done
            ? T.ink
            : isCurrent
                ? T.inkDim
                : T.inkFaint;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(width: 46, child: Center(child: marker)),
        const SizedBox(width: 14),
        Expanded(
          child: Text(_steps[i],
              style: T.mono.copyWith(fontSize: 13, color: color, letterSpacing: 0.5)),
        ),
      ]),
    );
  }

  Widget _errorBlock(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF2A1416),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: T.danger.withValues(alpha: 0.4)),
          ),
          child: Text(error ?? 'Connection failed.',
              textAlign: TextAlign.center,
              style: T.body.copyWith(color: T.ink, fontSize: 13)),
        ),
        const SizedBox(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          OutlinedButton(onPressed: onCancel, child: const Text('Back')),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry'),
          ),
        ]),
      ],
    );
  }
}
