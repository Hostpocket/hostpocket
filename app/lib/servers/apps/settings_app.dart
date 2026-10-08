// Servers module — Settings app: per-server desktop preferences (wallpaper),
// connection details, and credential management (forget cached secrets).

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../models/server_profile.dart';
import '../ssh/ssh_auth.dart';
import '../ssh/ssh_connection.dart';
import '../desktop/wallpaper.dart';
import 'app_kit.dart';

class SettingsApp extends StatelessWidget {
  const SettingsApp({
    super.key,
    required this.connection,
    required this.currentWallpaper,
    required this.onWallpaper,
    required this.secrets,
  });

  final ServerConnection connection;
  final String currentWallpaper;
  final ValueChanged<String> onWallpaper;
  final SshSecrets secrets;

  ServerProfile get profile => connection.profile;

  @override
  Widget build(BuildContext context) {
    return AppBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('Wallpaper'),
          _wallpapers(),
          const SizedBox(height: 24),
          const SectionLabel('Connection'),
          _detail('Server', profile.label),
          _detail('Endpoint', profile.endpoint),
          _detail('Auth', _authLabel(profile.authMode)),
          if (connection.remoteVersion != null)
            _detail('SSH server', connection.remoteVersion!),
          const SizedBox(height: 24),
          const SectionLabel('Credentials'),
          Text(
            'Passphrases and passwords for this server are stored only in your '
            'OS keychain. Forget them to be prompted again next time.',
            style: T.body.copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.key_off_rounded, size: 16),
            label: const Text('Forget saved credentials'),
            onPressed: () async {
              await secrets.forget(profile.id);
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
                  duration: Duration(seconds: 2),
                  backgroundColor: T.surfaceRaised,
                  content: Text('Cleared saved credentials for this server',
                      style: TextStyle(color: T.ink, fontSize: 13)),
                ));
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _wallpapers() {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final key in WallpaperPreset.keys)
          _WallpaperSwatch(
            wallpaper: key,
            selected: key == currentWallpaper,
            onTap: () => onWallpaper(key),
          ),
      ],
    );
  }

  Widget _detail(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 120,
                child: Text(k,
                    style: T.body.copyWith(color: T.inkFaint, fontSize: 13))),
            Expanded(
                child: SelectableText(v, style: T.bodyInk.copyWith(fontSize: 13))),
          ],
        ),
      );

  static String _authLabel(ServerAuthMode m) => switch (m) {
        ServerAuthMode.defaultKeys => 'Default SSH keys (~/.ssh)',
        ServerAuthMode.keyFile => 'Private key file',
        ServerAuthMode.vaultKey => 'Key from vault',
        ServerAuthMode.password => 'Password',
      };
}

class _WallpaperSwatch extends StatelessWidget {
  const _WallpaperSwatch(
      {required this.wallpaper, required this.selected, required this.onTap});
  final String wallpaper;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 108,
        height: 68,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? T.signal : Colors.white12,
            width: selected ? 2 : 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ServerWallpaper(wallpaper: wallpaper, animate: false),
              if (selected)
                const Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.check_circle_rounded,
                        size: 18, color: T.signal),
                  ),
                ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(wallpaper,
                      style: T.label.copyWith(fontSize: 8, color: Colors.white70)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
