import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import 'file_sender.dart';

/// One line above the terminal keys: what is being sent, how far along, and
/// what happened. Slides in with the first file and folds away by itself.
class SendStrip extends StatelessWidget {
  const SendStrip(
      {super.key, required this.send, required this.onClose, this.onRetry, this.waiting = 0});
  final FileSend? send;

  /// Files picked after this one.
  final int waiting;

  /// Cancel while sending, dismiss afterwards.
  final VoidCallback onClose;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final s = send;
    return AnimatedSize(
      duration: still ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: s == null
          ? const SizedBox(width: double.infinity)
          : ListenableBuilder(
              listenable: s, builder: (context, _) => _line(context, s, still)),
    );
  }

  Widget _line(BuildContext context, FileSend s, bool still) {
    final failed = s.state == SendState.failed;
    final sent = s.state == SendState.sent;
    final status = failed
        ? s.error!
        : sent
            ? 'Added to the prompt'
            : '${(s.progress * 100).floor()}%'
                '${waiting > 0 ? ', $waiting more waiting' : ''}';
    return Container(
      constraints: const BoxConstraints(minHeight: 52), // taller with big text
      color: T.surface,
      child: Stack(alignment: Alignment.centerLeft, children: [
        // The line itself fills as the file goes out.
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: failed ? 0 : s.progress),
            duration: still ? Duration.zero : const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            builder: (_, v, __) => FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: v.clamp(0.0, 1.0),
              child: const ColoredBox(color: Color(0x2462E88B)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
          child: Row(children: [
            Expanded(
              child: Semantics(
                // Announce the outcome, not every percent.
                liveRegion: failed || sent,
                label: '${s.file.name}. $status',
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: T.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600)),
                    Text(status,
                        maxLines: failed ? 4 : 1, // the reason, whole
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: failed ? T.danger : T.inkDim,
                            fontSize: 12,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ])),
                  ],
                ),
              ),
            ),
            if (failed && s.canRetry && onRetry != null)
              TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: T.ink, minimumSize: const Size(44, 44)),
                  onPressed: onRetry,
                  child: const Text('Try again')),
            if (!sent)
              IconButton(
                tooltip: failed ? 'Dismiss' : 'Cancel',
                icon: const Icon(Icons.close_rounded, size: 20, color: T.inkDim),
                onPressed: onClose,
              ),
          ]),
        ),
      ]),
    );
  }
}
