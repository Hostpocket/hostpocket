import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
          prefs.then((p) => p.setString('tether.last_host', _hostId.text.trim()));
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
      appBar: AppBar(title: const Text('Tether')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Text('Connect to your computer',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 24),
              TextField(
                controller: _hostId,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Host device ID',
                  hintText: 'THR-XXXX-XXXX',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Master password',
                  helperText: 'Verified peer-to-peer; never sent to a server.',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: _busy
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.link),
                label: Text(_busy
                    ? (pending ? 'Waiting for approval on your computer…' : 'Connecting…')
                    : 'Connect'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
