// Servers module — add/edit server form dialog. Returns a ServerFormResult of
// non-secret connection fields (secrets are collected at connect time, never
// here). Used by the picker for both "Add Server" and "Edit".

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'desktop/wallpaper.dart';
import 'models/key_store.dart';
import 'models/server_profile.dart';

class ServerFormResult {
  const ServerFormResult({
    required this.label,
    required this.host,
    required this.username,
    required this.port,
    required this.authMode,
    required this.identityFile,
    required this.keyId,
    required this.wallpaper,
    required this.color,
    required this.loginAs,
    required this.group,
    required this.codeServerUrl,
  });

  final String label;
  final String host;
  final String username;
  final int port;
  final ServerAuthMode authMode;
  final String? identityFile;
  final String? keyId;
  final String wallpaper;
  final int color;
  final String? loginAs;
  final String group;
  final String? codeServerUrl;
}

Future<ServerFormResult?> showServerForm(BuildContext context,
    {ServerProfile? initial, List<String> groups = const []}) {
  return showDialog<ServerFormResult>(
    context: context,
    builder: (_) => _ServerForm(initial: initial, groups: groups),
  );
}

const _palette = <int>[
  0xFF62E88B,
  0xFF5B8CFF,
  0xFF9B62E8,
  0xFFE8C662,
  0xFF42C9E8,
  0xFFE86262,
];

class _ServerForm extends StatefulWidget {
  const _ServerForm({this.initial, this.groups = const []});
  final ServerProfile? initial;
  final List<String> groups;

  @override
  State<_ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<_ServerForm> {
  late final TextEditingController _label;
  late final TextEditingController _host;
  late final TextEditingController _user;
  late final TextEditingController _port;
  late final TextEditingController _identity;
  late final TextEditingController _loginAs;
  late final TextEditingController _group;
  late final TextEditingController _code;
  late ServerAuthMode _auth;
  String? _keyId;
  late String _wallpaper;
  late int _color;
  String? _error;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _label = TextEditingController(text: i?.label ?? '');
    _host = TextEditingController(text: i?.host ?? '');
    _user = TextEditingController(text: i?.username ?? '');
    _port = TextEditingController(text: (i?.port ?? 22).toString());
    _identity = TextEditingController(text: i?.identityFile ?? '');
    _loginAs = TextEditingController(text: i?.loginAs ?? '');
    _group = TextEditingController(text: i?.group ?? '');
    _code = TextEditingController(text: i?.codeServerUrl ?? '');
    _auth = i?.authMode ?? ServerAuthMode.defaultKeys;
    _keyId = i?.keyId;
    _wallpaper = i?.wallpaper ?? 'aurora';
    _color = i?.color ?? _palette.first;
  }

  @override
  void dispose() {
    _label.dispose();
    _host.dispose();
    _user.dispose();
    _port.dispose();
    _identity.dispose();
    _loginAs.dispose();
    _group.dispose();
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _error = 'Host is required.');
      return;
    }
    final port = int.tryParse(_port.text.trim()) ?? 22;
    Navigator.pop(
      context,
      ServerFormResult(
        label: _label.text.trim().isEmpty ? host : _label.text.trim(),
        host: host,
        username: _user.text.trim().isEmpty ? 'root' : _user.text.trim(),
        port: port,
        authMode: _auth,
        identityFile: _auth == ServerAuthMode.keyFile &&
                _identity.text.trim().isNotEmpty
            ? _identity.text.trim()
            : null,
        keyId: _auth == ServerAuthMode.vaultKey ? _keyId : null,
        wallpaper: _wallpaper,
        color: _color,
        loginAs:
            _loginAs.text.trim().isEmpty ? null : _loginAs.text.trim(),
        group: _group.text.trim(),
        codeServerUrl:
            _code.text.trim().isEmpty ? null : _code.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: T.surfaceRaised,
      title: Text(widget.initial == null ? 'Add server' : 'Edit server'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field(_label, 'Label', hint: 'docs box'),
              Row(children: [
                Expanded(flex: 3, child: _field(_host, 'Host', hint: '16.16.57.247')),
                const SizedBox(width: 10),
                Expanded(child: _field(_port, 'Port', keyboard: TextInputType.number)),
              ]),
              _field(_user, 'Username', hint: 'root'),
              _field(_loginAs, 'Work as (optional)', hint: 'YELO — one-tap su in Terminal & PM2'),
              Row(children: [
                Expanded(child: _field(_group, 'Group (optional)', hint: 'beta, prod, staging…')),
                if (widget.groups.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 6),
                    child: PopupMenuButton<String>(
                      tooltip: 'Existing groups',
                      color: T.surfaceRaised,
                      onSelected: (g) => setState(() => _group.text = g),
                      itemBuilder: (_) => [
                        for (final g in widget.groups)
                          PopupMenuItem<String>(
                            value: g,
                            height: 36,
                            child: Text(g, style: T.bodyInk.copyWith(fontSize: 13)),
                          ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: T.line),
                        ),
                        child: const Icon(Icons.expand_more_rounded,
                            size: 18, color: T.inkDim),
                      ),
                    ),
                  ),
              ]),
              _field(_code, 'code-server URL (optional)',
                  hint: 'https://your-box/code — opens in the Code app'),
              const SizedBox(height: 14),
              Text('AUTHENTICATION', style: T.label.copyWith(fontSize: 9)),
              const SizedBox(height: 6),
              DropdownButtonFormField<ServerAuthMode>(
                initialValue: _auth,
                dropdownColor: T.surfaceRaised,
                style: T.bodyInk.copyWith(fontSize: 14),
                decoration: const InputDecoration(isDense: true),
                items: const [
                  DropdownMenuItem(
                      value: ServerAuthMode.defaultKeys,
                      child: Text('Default SSH keys (~/.ssh)')),
                  DropdownMenuItem(
                      value: ServerAuthMode.vaultKey,
                      child: Text('Key from vault')),
                  DropdownMenuItem(
                      value: ServerAuthMode.keyFile,
                      child: Text('Private key file')),
                  DropdownMenuItem(
                      value: ServerAuthMode.password, child: Text('Password')),
                ],
                onChanged: (v) => setState(() => _auth = v ?? _auth),
              ),
              if (_auth == ServerAuthMode.vaultKey) ...[
                const SizedBox(height: 8),
                _vaultKeyPicker(),
              ],
              if (_auth == ServerAuthMode.keyFile) ...[
                const SizedBox(height: 8),
                _field(_identity, 'Private key path',
                    hint: '/Users/you/.ssh/id_ed25519'),
              ],
              const SizedBox(height: 16),
              Text('WALLPAPER', style: T.label.copyWith(fontSize: 9)),
              const SizedBox(height: 8),
              _wallpaperRow(),
              const SizedBox(height: 16),
              Text('ACCENT', style: T.label.copyWith(fontSize: 9)),
              const SizedBox(height: 8),
              _colorRow(),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: T.body.copyWith(color: T.danger, fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }

  Widget _field(TextEditingController c, String label,
      {String? hint, TextInputType? keyboard}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        style: T.bodyInk.copyWith(fontSize: 14),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
        ),
      ),
    );
  }

  Widget _vaultKeyPicker() {
    final keys = KeyStore.instance.keys;
    if (keys.isEmpty) {
      return Text(
          'No keys in the vault yet. Add one from the Keys button on the '
          'servers screen (import your AWS .pem files), then pick it here.',
          style: T.body.copyWith(fontSize: 12, color: T.inkDim));
    }
    final valid = keys.any((k) => k.id == _keyId);
    return DropdownButtonFormField<String>(
      initialValue: valid ? _keyId : null,
      dropdownColor: T.surfaceRaised,
      style: T.bodyInk.copyWith(fontSize: 14),
      decoration: const InputDecoration(isDense: true, labelText: 'Vault key'),
      items: [
        for (final k in keys)
          DropdownMenuItem(
            value: k.id,
            child: Text('${k.label}  ·  ${k.type}',
                overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => setState(() => _keyId = v),
    );
  }

  Widget _wallpaperRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final key in WallpaperPreset.keys)
          GestureDetector(
            onTap: () => setState(() => _wallpaper = key),
            child: Container(
              width: 64,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: key == _wallpaper ? T.signal : Colors.white12,
                  width: key == _wallpaper ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: ServerWallpaper(wallpaper: key, animate: false),
              ),
            ),
          ),
      ],
    );
  }

  Widget _colorRow() {
    return Row(
      children: [
        for (final c in _palette)
          GestureDetector(
            onTap: () => setState(() => _color = c),
            child: Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(c),
                border: Border.all(
                  color: c == _color ? Colors.white : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
