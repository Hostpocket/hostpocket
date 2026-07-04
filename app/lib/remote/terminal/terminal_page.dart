import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../../core/protocol.dart';
import '../remote_engine.dart';

/// Live terminal over the reliable `terminal` data channel: either a fresh
/// shell on the host, or attached to an existing (agent) session by id.
class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key, required this.engine, this.attachTo});

  final RemoteEngine engine;

  /// Existing host session id to attach to; null = spawn a new shell.
  final String? attachTo;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final Terminal terminal;
  late final String sessionId;
  bool spawned = false;

  @override
  void initState() {
    super.initState();
    terminal = Terminal(maxLines: 10000);
    sessionId = widget.attachTo ??
        'shell-${DateTime.now().millisecondsSinceEpoch}';
    _wire();
  }

  Future<void> _wire() async {
    final peer = widget.engine.peer;
    if (peer == null) return;

    peer.on(Channels.terminal).listen((msg) {
      if (msg['sid'] != sessionId) return;
      switch (msg['t']) {
        case 'data':
          terminal.write(utf8.decode(base64Decode(msg['b'] as String),
              allowMalformed: true));
        case 'exit':
          terminal.write('\r\n[process exited: ${msg['code']}]\r\n');
      }
    });

    // Local keystrokes -> host PTY.
    terminal.onOutput = (data) {
      peer.send(Channels.terminal,
          TerminalMsg.data(sessionId, base64Encode(utf8.encode(data))));
    };
    terminal.onResize = (cols, rows, _, __) {
      peer.send(Channels.terminal, TerminalMsg.resize(sessionId, cols, rows));
    };

    await peer.ready(Channels.terminal);
    if (widget.attachTo != null) {
      peer.send(Channels.terminal, TerminalMsg.attach(sessionId));
      widget.engine.subscribeTail(sessionId);
    } else {
      peer.send(
        Channels.terminal,
        TerminalMsg.spawn(sessionId,
            cols: terminal.viewWidth, rows: terminal.viewHeight),
      );
      spawned = true;
    }
  }

  @override
  void dispose() {
    final peer = widget.engine.peer;
    if (peer != null) {
      if (spawned) {
        peer.send(Channels.terminal, TerminalMsg.kill(sessionId));
      } else {
        peer.send(Channels.terminal, TerminalMsg.detach(sessionId));
        widget.engine.unsubscribeTail(sessionId);
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.attachTo != null
            ? (widget.engine.agentSessions[widget.attachTo]?.title ?? 'session')
            : 'Terminal'),
      ),
      body: SafeArea(
        child: TerminalView(
          terminal,
          autofocus: true,
          backgroundOpacity: 1,
        ),
      ),
    );
  }
}
