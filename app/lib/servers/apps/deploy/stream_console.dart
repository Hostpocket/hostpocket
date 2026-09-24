// Servers module — a live streaming console. Runs a command via
// ServerConnection.execStream and shows output as it arrives (like watching a
// build in the terminal), with a running indicator, exit code, stop and clear.
// Shared by every Deploy tab so long builds never feel frozen.

import 'package:flutter/material.dart';

import '../../../ui/tether_style.dart';
import '../../ssh/ssh_connection.dart';

/// Drives one streaming command and holds its rolling output.
class StreamConsoleController extends ChangeNotifier {
  final StringBuffer _buf = StringBuffer();
  static const _cap = 200 * 1024; // keep the tail; builds can be chatty

  bool running = false;
  int? exitCode;
  ExecStream? _stream;

  String get text => _buf.toString();
  bool get hasRun => _buf.isNotEmpty || exitCode != null || running;

  Future<void> run(ServerConnection connection, String command) async {
    if (running) return;
    _buf.clear();
    exitCode = null;
    running = true;
    _append('\$ $command\n\n');
    notifyListeners();
    try {
      final s = await connection.execStream(command);
      _stream = s;
      s.output.listen(_append, onError: (e) => _append('\n[stream error] $e\n'));
      exitCode = await s.exitCode;
      _append('\n\n[exit ${exitCode ?? "?"}]\n');
    } catch (e) {
      _append('\n[failed to start] $e\n');
    } finally {
      running = false;
      _stream = null;
      notifyListeners();
    }
  }

  void _append(String chunk) {
    _buf.write(chunk);
    if (_buf.length > _cap) {
      final s = _buf.toString();
      _buf
        ..clear()
        ..write('…\n${s.substring(s.length - _cap)}');
    }
    notifyListeners();
  }

  Future<void> stop() async {
    await _stream?.kill();
  }

  void clear() {
    _buf.clear();
    exitCode = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _stream?.kill();
    super.dispose();
  }
}

/// Live output view for a [StreamConsoleController]. Auto-scrolls to the bottom
/// as new output arrives; shows a status strip with stop/clear.
class StreamConsole extends StatefulWidget {
  const StreamConsole({super.key, required this.controller});
  final StreamConsoleController controller;

  @override
  State<StreamConsole> createState() => _StreamConsoleState();
}

class _StreamConsoleState extends State<StreamConsole> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_autoScroll);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_autoScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return Column(
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                color: const Color(0xFF0A0A0D),
                child: c.text.isEmpty
                    ? Center(
                        child: Text('Output will stream here.',
                            style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
                      )
                    : SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.all(14),
                        child: SelectableText(
                          c.text,
                          style: T.mono.copyWith(
                              fontSize: 12, height: 1.4, letterSpacing: 0, color: T.inkDim),
                        ),
                      ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Colors.white10)),
              ),
              child: Row(children: [
                if (c.running) ...[
                  const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
                  const SizedBox(width: 8),
                  Text('running…', style: T.body.copyWith(fontSize: 12, color: T.signal)),
                ] else if (c.exitCode != null) ...[
                  Icon(c.exitCode == 0 ? Icons.check_circle_rounded : Icons.error_rounded,
                      size: 14, color: c.exitCode == 0 ? T.signal : T.danger),
                  const SizedBox(width: 6),
                  Text('exit ${c.exitCode}',
                      style: T.body.copyWith(
                          fontSize: 12,
                          color: c.exitCode == 0 ? T.inkDim : T.danger)),
                ] else
                  Text('idle', style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
                const Spacer(),
                if (c.running)
                  TextButton.icon(
                    onPressed: c.stop,
                    icon: const Icon(Icons.stop_rounded, size: 15, color: T.danger),
                    label: const Text('Stop', style: TextStyle(color: T.danger, fontSize: 12)),
                  )
                else if (c.hasRun)
                  TextButton(
                    onPressed: c.clear,
                    child: Text('Clear', style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
                  ),
              ]),
            ),
          ],
        );
      },
    );
  }
}
