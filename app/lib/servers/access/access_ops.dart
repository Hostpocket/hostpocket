// Servers module — Access Manager SSH operations. Grants/revokes SSH access by
// editing a target user's ~/.ssh/authorized_keys over sudo, and lists who has
// access. Injection-safe: usernames are validated against a strict allowlist
// and the public key travels base64-encoded (safe charset) and is decoded
// server-side, so a key comment can never break out into shell.

import 'dart:convert';

import '../ssh/ssh_connection.dart';
import 'people.dart';

final RegExp _safeUser = RegExp(r'^[A-Za-z0-9_.-]+$');

/// A login account discovered on a server, with its home directory.
class LoginUser {
  const LoginUser(this.name, this.home);
  final String name;
  final String home;
}

/// One key currently present in a user's authorized_keys.
class GrantedKey {
  const GrantedKey(this.raw);
  final String raw;
  String get type => parsePubKey(raw).type;
  String get comment => parsePubKey(raw).comment;
  String get short => keyShort(raw);
}

/// Result of a grant/revoke on one server.
class AccessResult {
  const AccessResult(this.ok, this.message);
  final bool ok;
  final String message;
}

class AccessOps {
  /// Discover real login accounts (uid 0 or >=1000, with a real shell). Falls
  /// back to a small default set if /etc/passwd can't be read.
  static Future<List<LoginUser>> discoverUsers(ServerConnection conn) async {
    try {
      final out = await conn.run(
          r"""getent passwd 2>/dev/null | awk -F: '($3==0 || $3>=1000) && $7 ~ /(bash|zsh|sh)$/ {print $1":"$6}'""");
      final users = <LoginUser>[];
      for (final line in out.split('\n')) {
        final t = line.trim();
        if (t.isEmpty || !t.contains(':')) continue;
        final i = t.indexOf(':');
        final name = t.substring(0, i);
        final home = t.substring(i + 1);
        if (_safeUser.hasMatch(name)) users.add(LoginUser(name, home));
      }
      if (users.isNotEmpty) return users;
    } catch (_) {}
    return const [LoginUser('root', '/root')];
  }

  /// Idempotently add [rawKey] to [user]'s authorized_keys. The key is base64
  /// piped so its comment can't inject shell.
  static Future<AccessResult> grantKey(
      ServerConnection conn, String user, String rawKey) async {
    if (!_safeUser.hasMatch(user)) return const AccessResult(false, 'Invalid user');
    if (!isValidPubKey(rawKey)) {
      return const AccessResult(false, 'Not a valid SSH public key');
    }
    final b64 = base64.encode(utf8.encode(rawKey.trim()));
    try {
      final r = await conn.runResult(_grantScript(user, b64));
      final out = r.stdout;
      if (out.contains('NOSUDO')) {
        return const AccessResult(false, 'sudo not permitted for this login');
      }
      if (out.contains('ADDED')) return const AccessResult(true, 'Access granted');
      if (out.contains('ALREADY')) {
        return const AccessResult(true, 'Already had access');
      }
      final err = r.stderr.trim();
      return AccessResult(false, err.isEmpty ? 'Failed to grant' : err);
    } catch (e) {
      return AccessResult(false, e.toString());
    }
  }

  static String _grantScript(String user, String b64) => '''
u='$user'
k="\$(echo '$b64' | base64 -d)"
h="\$(getent passwd "\$u" | cut -d: -f6)"; [ -n "\$h" ] || h="/home/\$u"
sudo -n mkdir -p "\$h/.ssh" && sudo -n touch "\$h/.ssh/authorized_keys" || { echo NOSUDO; exit 0; }
if sudo -n grep -qxF "\$k" "\$h/.ssh/authorized_keys"; then echo ALREADY; else printf '%s\\n' "\$k" | sudo -n tee -a "\$h/.ssh/authorized_keys" >/dev/null && echo ADDED; fi
sudo -n chown -R "\$u" "\$h/.ssh" 2>/dev/null
sudo -n chmod 700 "\$h/.ssh" 2>/dev/null
sudo -n chmod 600 "\$h/.ssh/authorized_keys" 2>/dev/null
''';

  /// Remove a key line from [user]'s authorized_keys (keeps a .tether.bak).
  static Future<AccessResult> revokeKey(
      ServerConnection conn, String user, String rawKey) async {
    if (!_safeUser.hasMatch(user)) return const AccessResult(false, 'Invalid user');
    final b64 = base64.encode(utf8.encode(rawKey.trim()));
    try {
      final r = await conn.runResult(_revokeScript(user, b64));
      final out = r.stdout;
      if (out.contains('NOFILE')) return const AccessResult(false, 'No authorized_keys');
      if (out.contains('NOSUDO')) {
        return const AccessResult(false, 'sudo not permitted for this login');
      }
      if (out.contains('REMOVED')) return const AccessResult(true, 'Access revoked');
      if (out.contains('NOTFOUND')) {
        return const AccessResult(true, 'Key was not present');
      }
      final err = r.stderr.trim();
      return AccessResult(false, err.isEmpty ? 'Failed to revoke' : err);
    } catch (e) {
      return AccessResult(false, e.toString());
    }
  }

  static String _revokeScript(String user, String b64) => '''
u='$user'
k="\$(echo '$b64' | base64 -d)"
h="\$(getent passwd "\$u" | cut -d: -f6)"; [ -n "\$h" ] || h="/home/\$u"
f="\$h/.ssh/authorized_keys"
sudo -n test -f "\$f" || { echo NOFILE; exit 0; }
if sudo -n grep -qxF "\$k" "\$f"; then :; else echo NOTFOUND; exit 0; fi
sudo -n cp "\$f" "\$f.tether.bak" 2>/dev/null || { echo NOSUDO; exit 0; }
sudo -n grep -vxF "\$k" "\$f.tether.bak" | sudo -n tee "\$f" >/dev/null && echo REMOVED
sudo -n chown "\$u" "\$f" 2>/dev/null; sudo -n chmod 600 "\$f" 2>/dev/null
''';

  /// List the keys currently authorized for [user].
  static Future<List<GrantedKey>> listKeys(
      ServerConnection conn, String user) async {
    if (!_safeUser.hasMatch(user)) return const [];
    try {
      final out = await conn.run('''
u='$user'
h="\$(getent passwd "\$u" | cut -d: -f6)"; [ -n "\$h" ] || h="/home/\$u"
sudo -n cat "\$h/.ssh/authorized_keys" 2>/dev/null
''');
      final keys = <GrantedKey>[];
      for (final line in out.split('\n')) {
        final t = line.trim();
        if (t.isEmpty || t.startsWith('#')) continue;
        if (isValidPubKey(t)) keys.add(GrantedKey(t));
      }
      return keys;
    } catch (_) {
      return const [];
    }
  }
}
