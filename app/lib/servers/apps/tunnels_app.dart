// Servers module — Tunnels app: create and manage SSH port forwards (local
// and remote) with live connection counts. Closes the Termius port-forwarding
// gap. No idle cost — a tunnel only holds a socket listener while it's on.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../net/tunnel.dart';
import 'app_kit.dart';

class TunnelsApp extends StatefulWidget {
  const TunnelsApp({super.key, required this.manager});
  final TunnelManager manager;

  @override
  State<TunnelsApp> createState() => _TunnelsAppState();
}

class _TunnelsAppState extends State<TunnelsApp> {
  TunnelType _type = TunnelType.local;
  final _listenCtrl = TextEditingController();
  final _hostCtrl = TextEditingController(text: 'localhost');
  final _destCtrl = TextEditingController();

  @override
  void dispose() {
    _listenCtrl.dispose();
    _hostCtrl.dispose();
    _destCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final listen = int.tryParse(_listenCtrl.text.trim());
    final dest = int.tryParse(_destCtrl.text.trim());
    final host = _hostCtrl.text.trim();
    if (listen == null || dest == null || host.isEmpty) {
      _toast('Enter a listen port, destination host and port.');
      return;
    }
    await widget.manager.create(
      type: _type,
      listenPort: listen,
      destHost: host,
      destPort: dest,
    );
  }

  void _toast(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
            duration: const Duration(seconds: 3),
            backgroundColor: T.surfaceRaised,
            content: Text(m, style: const TextStyle(color: T.ink, fontSize: 13))),
      );

  @override
  Widget build(BuildContext context) {
    return AppBody(
      scroll: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _form(),
          const Divider(height: 1, color: Colors.white10),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _form() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            _typeChip('Local  (-L)', TunnelType.local),
            const SizedBox(width: 8),
            _typeChip('Remote  (-R)', TunnelType.remote),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _type == TunnelType.local
                    ? 'Bind a local port and reach a host the server can see.'
                    : 'Server listens and forwards back to a local target.',
                style: T.body.copyWith(fontSize: 11, color: T.inkFaint),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            _numField(_listenCtrl,
                _type == TunnelType.local ? 'local port' : 'server port', 90),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_rounded, size: 16, color: T.inkFaint),
            const SizedBox(width: 8),
            Expanded(child: _textField(_hostCtrl, 'destination host')),
            const SizedBox(width: 8),
            _numField(_destCtrl, 'port', 80),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _create,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _typeChip(String label, TunnelType type) {
    final on = _type == type;
    return GestureDetector(
      onTap: () => setState(() => _type = type),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: on ? T.signal.withValues(alpha: 0.16) : T.surfaceRaised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? T.signal : T.line),
        ),
        child: Text(label,
            style: T.body.copyWith(
                fontSize: 12,
                color: on ? T.ink : T.inkDim,
                fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _numField(TextEditingController c, String hint, double w) => SizedBox(
        width: w,
        height: 32,
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          style: T.mono.copyWith(fontSize: 12),
          decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7)),
        ),
      );

  Widget _textField(TextEditingController c, String hint) => SizedBox(
        height: 32,
        child: TextField(
          controller: c,
          style: T.mono.copyWith(fontSize: 12),
          decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7)),
        ),
      );

  Widget _list() {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final tunnels = widget.manager.tunnels;
        if (tunnels.isEmpty) {
          return const AppState(
            icon: Icons.cable_rounded,
            title: 'No tunnels',
            subtitle: 'Create a local or remote port forward above.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 6),
          itemCount: tunnels.length,
          separatorBuilder: (_, __) =>
              const Divider(height: 1, color: Colors.white10),
          itemBuilder: (_, i) => _tile(tunnels[i]),
        );
      },
    );
  }

  Widget _tile(Tunnel t) {
    final color = t.error != null
        ? T.danger
        : (t.running ? T.signal : T.inkFaint);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.label,
                  style: T.mono.copyWith(fontSize: 13, color: T.ink, letterSpacing: 0)),
              const SizedBox(height: 2),
              Text(
                t.error != null
                    ? t.error!
                    : '${t.type == TunnelType.local ? "local" : "remote"} · ${t.connections} connection${t.connections == 1 ? "" : "s"}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.body.copyWith(
                    fontSize: 11.5,
                    color: t.error != null ? T.danger : T.inkFaint),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Stop',
          iconSize: 16,
          color: T.danger,
          onPressed: () => widget.manager.stop(t.id),
          icon: const Icon(Icons.stop_circle_rounded),
        ),
      ]),
    );
  }
}
