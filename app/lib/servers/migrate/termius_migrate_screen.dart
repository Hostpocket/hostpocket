// Servers module — "Migrate from Termius" screen. Termius removed its own
// export, so Tether drops a small, auditable extractor (bundled as assets) to
// disk, guides the user to run it (one tap on macOS), and then hands the result
// to Tether's existing "Import servers" + key vault. Nothing is uploaded; the
// extractor decrypts the local Termius store with Termius's own modules.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';

/// Guided Termius -> Tether migration. [onImportServers] re-uses the picker's
/// existing "Import servers" flow; the key vault is opened via [onOpenKeys].
class TermiusMigrateScreen extends StatefulWidget {
  const TermiusMigrateScreen({
    super.key,
    required this.onImportServers,
    required this.onOpenKeys,
  });

  final Future<void> Function() onImportServers;
  final VoidCallback onOpenKeys;

  @override
  State<TermiusMigrateScreen> createState() => _TermiusMigrateScreenState();
}

class _TermiusMigrateScreenState extends State<TermiusMigrateScreen> {
  bool _busy = false;
  String? _toolDir; // where we dropped the extractor scripts
  final List<String> _log = [];

  String get _home =>
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.';
  String get _outDir => '$_home/termius-export';

  bool get _termiusInstalled {
    const mac = ['/Applications/Termius.app'];
    // .deb/.rpm, snap, flatpak, and AppImage (data dir) layouts.
    final linux = [
      '/opt/Termius', '/usr/lib/termius', '$_home/.local/share/Termius',
      '/snap/termius-app', '$_home/snap/termius-app',
      '/var/lib/flatpak/app/com.termius.Termius', '$_home/.var/app/com.termius.Termius',
      '$_home/.config/Termius',
    ];
    final win = [
      '${Platform.environment['LOCALAPPDATA'] ?? ''}/Programs/Termius/Termius.exe',
      'C:/Program Files/Termius/Termius.exe',
    ];
    final cands = Platform.isMacOS ? mac : (Platform.isWindows ? win : linux);
    return cands.any((p) => p.isNotEmpty && FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound);
  }

  void _say(String m) {
    if (mounted) setState(() => _log.add(m));
  }

  /// Write the bundled extractor to disk so the user doesn't download anything.
  Future<String> _dropScripts() async {
    final dir = Directory('$_outDir/tool');
    await dir.create(recursive: true);
    for (final name in ['extract.mjs', 'decrypt-child.cjs', 'format.mjs']) {
      final data = await rootBundle.loadString('assets/termius_migrate/$name');
      await File('${dir.path}/$name').writeAsString(data);
    }
    if (mounted) setState(() => _toolDir = dir.path);
    return dir.path;
  }

  String _commandFor(String dir) =>
      'node "$dir/extract.mjs" --out "$_outDir" && node "$dir/format.mjs" --out "$_outDir"';

  /// macOS one-tap: run the extractor via a login shell (GUI apps don't inherit
  /// the user's PATH, so a bare `node` wouldn't be found), then stage config +
  /// keys where Tether's importers look and open the existing import flow.
  Future<void> _runMac() async {
    setState(() { _busy = true; _log.clear(); });
    try {
      _say('Quitting Termius so it can relaunch with a local debug port…');
      await Process.run('osascript', ['-e', 'quit app "Termius"']);
      await Future<void>.delayed(const Duration(seconds: 2));
      final dir = await _dropScripts();
      _say('Extracting + decrypting your Termius store…');
      final r = await Process.run('/bin/zsh', ['-lc', _commandFor(dir)], environment: {
        'PATH': '/opt/homebrew/bin:/usr/local/bin:${Platform.environment['PATH'] ?? '/usr/bin:/bin'}',
      });
      final out = (r.stdout as String).trim();
      if (out.isNotEmpty) _say(out);
      if (r.exitCode != 0) {
        final err = (r.stderr as String).trim();
        _say('! ${err.isEmpty ? 'extractor failed (is Node 22+ installed?)' : err}');
        _say('Tip: install Node (brew install node), or use "Copy extractor command".');
        return;
      }
      await _stageForImport();
      _say('Done. Opening Import servers…');
      if (mounted) await widget.onImportServers();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Put extracted artifacts where Tether's importers look: merge hosts into
  /// ~/.ssh/config (append-only, never clobber) and copy keys into ~/.ssh.
  Future<void> _stageForImport() async {
    final cfg = File('$_outDir/config');
    if (await cfg.exists()) {
      await Directory('$_home/.ssh').create(recursive: true);
      final sshCfg = File('$_home/.ssh/config');
      final add = await cfg.readAsString();
      if (await sshCfg.exists()) {
        final cur = await sshCfg.readAsString();
        if (!cur.contains('termius-migrate')) {
          await sshCfg.writeAsString('$cur\n$add', mode: FileMode.append, flush: true);
        }
      } else {
        await sshCfg.writeAsString(add, flush: true);
      }
      _say('Merged hosts into ~/.ssh/config');
    }
    final keys = Directory('$_outDir/keys');
    if (await keys.exists()) {
      var n = 0;
      await for (final f in keys.list()) {
        if (f is File) {
          final dest = '$_home/.ssh/${f.uri.pathSegments.last}';
          await f.copy(dest);
          try { await Process.run('chmod', ['600', dest]); } catch (_) {}
          n++;
        }
      }
      if (n > 0) _say('Copied $n key(s) into ~/.ssh for the key vault');
    }
  }

  Future<void> _copyCmd() async {
    final dir = _toolDir ?? await _dropScripts();
    await Clipboard.setData(ClipboardData(text: _commandFor(dir)));
    _say('Command copied. Paste it into a terminal, then tap "Import servers".');
  }

  @override
  Widget build(BuildContext context) {
    final installed = _termiusInstalled;
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: T.bg,
        title: const Text('MIGRATE FROM TERMIUS', style: T.label),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Text('Bring your Termius hosts and keys into Hostpocket',
              style: T.bodyInk.copyWith(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(
            'Termius disabled its own export, so Hostpocket decrypts your local '
            'Termius store with Termius\'s own modules and feeds the result to '
            'the importers below. Nothing leaves this machine.',
            style: T.body.copyWith(fontSize: 13),
          ),
          const SizedBox(height: 16),
          _statusChip(installed),
          const SizedBox(height: 20),
          if (Platform.isMacOS) ...[
            FilledButton.icon(
              onPressed: _busy || !installed ? null : _runMac,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(_busy ? 'Migrating…' : 'Migrate now (automatic)'),
            ),
            const SizedBox(height: 8),
            Text('Needs Node.js + Termius installed and logged in. Quits Termius '
                'briefly to read its store, then opens Import servers.',
                style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
            const SizedBox(height: 16),
          ],
          Text(
              Platform.isMacOS
                  ? 'Prefer to run it yourself (or automatic didn\'t work)? Copy the command:'
                  : 'Run the extractor in a terminal, then import:',
              style: T.bodyInk.copyWith(fontSize: 14)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _copyCmd,
            icon: const Icon(Icons.content_copy_rounded, size: 16),
            label: const Text('Copy extractor command'),
          ),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: () => widget.onImportServers(),
              icon: const Icon(Icons.dns_rounded, size: 16),
              label: const Text('Import servers'),
            )),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(
              onPressed: widget.onOpenKeys,
              icon: const Icon(Icons.vpn_key_rounded, size: 16),
              label: const Text('Key vault'),
            )),
          ]),
          const SizedBox(height: 20),

          if (_log.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: T.br,
                border: Border.all(color: T.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final l in _log)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(l,
                          style: T.mono.copyWith(
                              fontSize: 11,
                              color: l.startsWith('!') ? T.danger : T.inkDim)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          Text('When you\'re done, delete the export — it holds plaintext keys:',
              style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
          const SizedBox(height: 4),
          SelectableText('rm -rf $_outDir',
              style: T.mono.copyWith(fontSize: 11, color: T.inkDim)),
        ],
      ),
    );
  }

  Widget _statusChip(bool installed) {
    final c = installed ? T.signal : T.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: T.br,
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(installed ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 16, color: c),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
              installed
                  ? 'Termius detected on this machine'
                  : 'Termius not found here — install it, or run the CLI tool',
              style: T.body.copyWith(fontSize: 12, color: c)),
        ),
      ]),
    );
  }
}
