// Servers module — SSH key vault UI (Termius-style). Store labeled private
// keys; the key material lives only in the OS keychain (see KeyStore). Import
// your AWS .pem files in one tap (scan ~/.ssh, ~/Downloads, ~/.aws) or paste a
// key. Assign a key to a server from the server form's "Key from vault" option.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../models/key_store.dart';

class KeyVaultScreen extends StatefulWidget {
  const KeyVaultScreen({super.key});

  @override
  State<KeyVaultScreen> createState() => _KeyVaultScreenState();
}

class _KeyVaultScreenState extends State<KeyVaultScreen> {
  final KeyStore _ks = KeyStore.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!_ks.loaded) _ks.load();
  }

  void _toast(String msg) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      backgroundColor: T.surfaceRaised,
      content: Text(msg, style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: T.bg,
        title: const Text('SSH KEYS', style: T.label),
        actions: [
          TextButton.icon(
            onPressed: _busy ? null : _scanImport,
            icon: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download_rounded, size: 16, color: T.signal),
            label: Text('Import',
                style: T.body.copyWith(fontSize: 12, color: T.signal)),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: _addPaste,
            icon: const Icon(Icons.add_rounded, size: 16, color: T.inkDim),
            label: Text('Add',
                style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: AnimatedBuilder(
        animation: _ks,
        builder: (_, __) {
          final keys = _ks.keys;
          if (keys.isEmpty) return _empty();
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            itemCount: keys.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, i) => _row(keys[i]),
          );
        },
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.vpn_key_rounded, size: 40, color: T.inkFaint),
            const SizedBox(height: 16),
            Text('No SSH keys yet',
                style: T.bodyInk
                    .copyWith(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              'Bring your keys over from Termius: Import pulls every private key '
              'from ~/.ssh, ~/Downloads and ~/.aws; Add pastes one. Keys are '
              'kept in your Mac keychain — never written to a file by Hostpocket.',
              textAlign: TextAlign.center,
              style: T.body.copyWith(fontSize: 13),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _busy ? null : _scanImport,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Import from ~/.ssh, ~/Downloads, ~/.aws'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(SshKey k) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: T.br,
        border: Border.all(color: T.line),
      ),
      child: Row(children: [
        const Icon(Icons.vpn_key_rounded, size: 18, color: T.signal),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k.label,
                style: T.bodyInk.copyWith(fontSize: 14),
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text('${k.type}${k.encrypted ? " · passphrase" : ""}'
                '${k.source != null ? " · ${k.source}" : ""}',
                style: T.body.copyWith(fontSize: 11, color: T.inkFaint),
                overflow: TextOverflow.ellipsis),
          ]),
        ),
        IconButton(
            tooltip: 'Rename',
            iconSize: 16,
            color: T.inkDim,
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => _rename(k)),
        IconButton(
            tooltip: 'Delete',
            iconSize: 16,
            color: T.inkDim,
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => _delete(k)),
      ]),
    );
  }

  Future<void> _scanImport() async {
    setState(() => _busy = true);
    List<DiscoveredKey> found = const [];
    Object? err;
    try {
      found = await _ks.scanCommonLocations();
    } catch (e) {
      err = e;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (err != null) {
      _toast('Scan failed: $err');
      return;
    }
    if (found.isEmpty) {
      _toast('No private keys found in ~/.ssh, ~/Downloads or ~/.aws — '
          'use Add to paste one.');
      return;
    }
    final selected = <String>{...found.map((f) => f.path)};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: Text(
              'Import ${found.length} key${found.length == 1 ? "" : "s"}'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    'Found private keys on this Mac — pick which to add to the '
                    'vault. The original files stay where they are.',
                    style: T.body.copyWith(fontSize: 13)),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final f in found)
                        CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: T.signal,
                          value: selected.contains(f.path),
                          onChanged: (v) => setInner(() => v == true
                              ? selected.add(f.path)
                              : selected.remove(f.path)),
                          title: Text(f.label,
                              style: T.bodyInk.copyWith(fontSize: 13)),
                          subtitle: Text('${f.type}  ·  ${f.path}',
                              style: T.body.copyWith(fontSize: 11),
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Import')),
          ],
        ),
      ),
    );
    if (ok == true && selected.isNotEmpty) {
      final n = await _ks.importPaths(selected);
      if (mounted) {
        setState(() {});
        _toast('Imported $n key${n == 1 ? "" : "s"}');
      }
    }
  }

  Future<void> _addPaste() async {
    final labelC = TextEditingController();
    final pemC = TextEditingController();
    final phraseC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Add a key'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: labelC,
                  style: T.bodyInk.copyWith(fontSize: 14),
                  decoration: const InputDecoration(
                      isDense: true, labelText: 'Label', hintText: 'prod-web'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pemC,
                  minLines: 5,
                  maxLines: 10,
                  style: T.mono.copyWith(fontSize: 11, letterSpacing: 0),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Private key (PEM / OpenSSH)',
                    hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phraseC,
                  obscureText: true,
                  style: T.bodyInk.copyWith(fontSize: 14),
                  decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Passphrase (only if the key is encrypted)'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await _ks.addFromPem(
          label: labelC.text,
          pem: pemC.text,
          passphrase: phraseC.text.isEmpty ? null : phraseC.text,
        );
        if (mounted) {
          setState(() {});
          _toast('Key added to the vault');
        }
      } on FormatException catch (e) {
        _toast(e.message);
      } catch (_) {
        _toast('Could not read that key — check the PEM text.');
      }
    }
    labelC.dispose();
    pemC.dispose();
    phraseC.dispose();
  }

  Future<void> _rename(SshKey k) async {
    final c = TextEditingController(text: k.label);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Rename key'),
        content: TextField(
          controller: c,
          autofocus: true,
          style: T.bodyInk.copyWith(fontSize: 14),
          decoration: const InputDecoration(isDense: true, labelText: 'Label'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (name != null && name.isNotEmpty) {
      await _ks.rename(k.id, name);
      if (mounted) setState(() {});
    }
  }

  Future<void> _delete(SshKey k) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text('Delete "${k.label}"?'),
        content: Text(
            'Removes the key from the vault and the keychain. Servers set to '
            'use it will need another key. This cannot be undone.',
            style: T.body.copyWith(fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: T.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await _ks.remove(k.id);
      if (mounted) {
        setState(() {});
        _toast('Key deleted');
      }
    }
  }
}
