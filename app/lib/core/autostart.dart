import 'dart:io';

/// "Start Hostpocket when I log in" — native, no plugin (keeps the app small):
///  - macOS:   ~/Library/LaunchAgents/dev.tether.hostpocket.plist (open -a)
///  - Windows: HKCU\Software\Microsoft\Windows\CurrentVersion\Run "Tether"
///  - Linux:   ~/.config/autostart/tether.desktop
/// All per-user; nothing needs admin rights. Fail-silent: returns false.
class Autostart {
  static const _label = 'dev.tether.hostpocket';
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  static String get _home =>
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';

  static File get _macPlist =>
      File('$_home/Library/LaunchAgents/$_label.plist');
  static File get _linuxDesktop =>
      File('$_home/.config/autostart/tether.desktop');

  static bool get supported =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  static Future<bool> isEnabled() async {
    try {
      if (Platform.isMacOS) return _macPlist.existsSync();
      if (Platform.isLinux) return _linuxDesktop.existsSync();
      if (Platform.isWindows) {
        final r = await Process.run('reg', ['query', _runKey, '/v', 'Tether']);
        return r.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> setEnabled(bool on) async {
    try {
      if (Platform.isMacOS) {
        if (!on) {
          if (_macPlist.existsSync()) _macPlist.deleteSync();
          return true;
        }
        // The running bundle, e.g. /Applications/tether.app.
        final exe = Platform.resolvedExecutable; // …/tether.app/Contents/MacOS/tether
        final i = exe.indexOf('.app/');
        final app = i > 0 ? exe.substring(0, i + 4) : '/Applications/tether.app';
        _macPlist.parent.createSync(recursive: true);
        _macPlist.writeAsStringSync('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$_label</string>
  <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>-a</string><string>${_xml(app)}</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
''');
        return true;
      }
      if (Platform.isWindows) {
        final r = on
            ? await Process.run('reg', [
                'add', _runKey, '/v', 'Tether', '/t', 'REG_SZ',
                '/d', '"${Platform.resolvedExecutable}"', '/f'
              ])
            : await Process.run('reg', ['delete', _runKey, '/v', 'Tether', '/f']);
        return r.exitCode == 0 || !on;
      }
      if (Platform.isLinux) {
        if (!on) {
          if (_linuxDesktop.existsSync()) _linuxDesktop.deleteSync();
          return true;
        }
        _linuxDesktop.parent.createSync(recursive: true);
        _linuxDesktop.writeAsStringSync('''[Desktop Entry]
Type=Application
Name=Hostpocket
Exec=${desktopExec(Platform.resolvedExecutable)}
X-GNOME-Autostart-enabled=true
''');
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Desktop Entry spec: quote, then escape what stays special inside quotes.
  static String desktopExec(String path) {
    final q = path.replaceAllMapped(RegExp(r'[\\"`$]'), (m) => '\\${m[0]}');
    return '"${q.replaceAll(r'\', r'\\').replaceAll('%', '%%')}"';
  }

  static String _xml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
}
