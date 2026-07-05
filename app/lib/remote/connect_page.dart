import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/tether_style.dart';
import 'dashboard/agent_dashboard.dart';
import 'remote_engine.dart';

/// Remote mode entry: host device ID + master password -> Agent Dashboard.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.signalingUrl});

  final Uri signalingUrl;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _hostId = TextEditingController();
  final _password = TextEditingController();
  RemoteEngine? _engine;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restoreLastHost();
  }

  Future<void> _restoreLastHost() async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getString('tether.last_host');
    if (last != null && mounted) setState(() => _hostId.text = last);
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final engine = RemoteEngine(
      signalingUrl: widget.signalingUrl,
      hostDeviceId: _hostId.text.trim().toUpperCase(),
      deviceName: Platform.localHostname,
    );
    _engine = engine;

    engine.addListener(() {
      if (!mounted) return;
      switch (engine.phase) {
        case RemotePhase.connected:
          final prefs = SharedPreferences.getInstance();
          prefs.then(
              (p) => p.setString('tether.last_host', _hostId.text.trim()));
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => AgentDashboard(engine: engine)),
          );
        case RemotePhase.failed:
          setState(() {
            _busy = false;
            _error = engine.failureReason;
          });
        case RemotePhase.pendingApproval:
          setState(() {}); // show the "check your computer" hint
        default:
          break;
      }
    });

    await engine.connect(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _engine?.phase == RemotePhase.pendingApproval;
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(28),
              children: [
                Text('TETHER', style: T.label),
                const SizedBox(height: 12),
                Text('REACH YOUR\nMACHINE', style: T.display(context)),
                const SizedBox(height: 8),
                Text('Direct, end-to-end encrypted. No cloud in the middle.',
                    style: T.body),
                const SizedBox(height: 36),
                TextField(
                  controller: _hostId,
                  textCapitalization: TextCapitalization.characters,
                  style: T.mono.copyWith(fontSize: 18),
                  decoration: const InputDecoration(
                    labelText: 'Computer ID',
                    hintText: 'THR-XXXX-XXXX',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Master password',
                    helperText:
                        'Verified peer-to-peer; never sent to a server.',
                  ),
                  onSubmitted: (_) => _connect(),
                ),
                const SizedBox(height: 28),
                FilledButton(
                  onPressed: _busy ? null : _connect,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_busy) ...[
                          const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: T.bg)),
                          const SizedBox(width: 12),
                        ],
                        Text(
                          _busy
                              ? (pending
                                  ? 'APPROVE ON YOUR COMPUTER…'
                                  : 'CONNECTING…')
                              : 'CONNECT',
                          style: const TextStyle(letterSpacing: 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
                if (pending) ...[
                  const SizedBox(height: 18),
                  const TStatus('Waiting for approval on the computer',
                      color: T.amber),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 18),
                  Text(_error!, style: T.body.copyWith(color: T.danger)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
