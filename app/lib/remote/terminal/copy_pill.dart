import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../../ui/tether_style.dart';

/// Appears while terminal text is selected (press and hold, then drag).
/// Phones have no Cmd C, so without it a selection leads nowhere.
class CopyPill extends StatelessWidget {
  const CopyPill({super.key, required this.selection, required this.onCopy});
  final TerminalController selection;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) => AnimatedSwitcher(
        duration: still ? Duration.zero : const Duration(milliseconds: 140),
        child: selection.selection == null
            ? const SizedBox.shrink()
            : FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: T.ink,
                    foregroundColor: T.bg,
                    minimumSize: const Size(88, 44)),
                onPressed: onCopy,
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy'),
              ),
      ),
    );
  }
}
