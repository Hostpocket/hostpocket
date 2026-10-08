// Servers module — SSH credential resolution.
//
// Safety: private KEYS are never copied or stored by Tether; we read the
// user's existing OpenSSH key files at connect time and hand them to dartssh2
// in memory. Only passphrases/passwords are cached, and only in the OS
// keychain via flutter_secure_storage — never in prefs or the profile JSON.

import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/key_store.dart';
import '../models/server_profile.dart';

/// Per-profile secret vault backed by the OS keychain. Keys are namespaced by
/// the profile id so removing a server can wipe exactly its secrets.
class SshSecrets {
  const SshSecrets([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  String _pass(String id) => 'tether.server.$id.passphrase';
  String _pw(String id) => 'tether.server.$id.password';

  Future<String?> passphrase(String id) => _read(_pass(id));
  Future<String?> password(String id) => _read(_pw(id));
  Future<void> setPassphrase(String id, String v) => _write(_pass(id), v);
  Future<void> setPassword(String id, String v) => _write(_pw(id), v);

  Future<void> forget(String id) async {
    await _delete(_pass(id));
    await _delete(_pw(id));
  }

  Future<String?> _read(String k) async {
    try {
      return await _storage.read(key: k);
    } catch (_) {
      return null; // keychain unavailable — fall back to prompting
    }
  }

  Future<void> _write(String k, String v) async {
    try {
      await _storage.write(key: k, value: v);
    } catch (_) {}
  }

  Future<void> _delete(String k) async {
    try {
      await _storage.delete(key: k);
    } catch (_) {}
  }
}

/// What dartssh2 needs to authenticate: key identities and/or a password.
class ResolvedAuth {
  const ResolvedAuth({this.identities = const [], this.password});
  final List<SSHKeyPair> identities;
  final String? password;
}

/// Raised when we need a secret (passphrase/password) but have none and no way
/// to ask for one. Callers surface this as a friendly "credentials needed".
class SshAuthNeeded implements Exception {
  const SshAuthNeeded(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Prompt callback: asks the UI for a secret. [secret] indicates what's being
/// requested so the dialog can label itself ("Passphrase for id_ed25519").
/// Returns null if the user cancels.
typedef SecretPrompt = Future<String?> Function(String label, bool isPassphrase);

class SshAuth {
  const SshAuth._();

  /// Resolve credentials for [profile]. Reads keys/secrets as needed, caching
  /// any freshly-entered secret in the keychain. Throws [SshAuthNeeded] when a
  /// required secret is missing and no [prompt] was supplied.
  static Future<ResolvedAuth> resolve(
    ServerProfile profile, {
    required SshSecrets secrets,
    SecretPrompt? prompt,
  }) async {
    switch (profile.authMode) {
      case ServerAuthMode.password:
        var pw = await secrets.password(profile.id);
        if (pw == null || pw.isEmpty) {
          pw = await prompt?.call('Password for ${profile.target}', false);
          if (pw == null || pw.isEmpty) {
            throw const SshAuthNeeded('A password is required to connect.');
          }
          await secrets.setPassword(profile.id, pw);
        }
        return ResolvedAuth(password: pw);

      case ServerAuthMode.keyFile:
        final path = profile.identityFile;
        if (path == null || path.isEmpty) {
          throw const SshAuthNeeded('No private key file is configured.');
        }
        final id = await _loadKey(profile, path, secrets: secrets, prompt: prompt);
        return ResolvedAuth(identities: id);

      case ServerAuthMode.vaultKey:
        final keyId = profile.keyId;
        if (keyId == null || keyId.isEmpty) {
          throw const SshAuthNeeded('No key selected from the vault.');
        }
        return ResolvedAuth(
            identities: await _loadVaultKey(keyId, prompt: prompt));

      case ServerAuthMode.defaultKeys:
        final home = Platform.environment['HOME'] ??
            Platform.environment['USERPROFILE'] ??
            '';
        final identities = <SSHKeyPair>[];
        for (final name in const ['id_ed25519', 'id_ecdsa', 'id_rsa']) {
          final p = '$home/.ssh/$name';
          if (!await File(p).exists()) continue;
          try {
            identities.addAll(
                await _loadKey(profile, p, secrets: secrets, prompt: prompt));
          } on SshAuthNeeded {
            rethrow;
          } catch (_) {
            // Skip an unreadable/unparseable key and try the next one.
          }
        }
        if (identities.isEmpty) {
          throw const SshAuthNeeded(
              'No usable key in ~/.ssh. Add a key or switch to password auth.');
        }
        return ResolvedAuth(identities: identities);
    }
  }

  /// Read + parse a private key file, handling encrypted PEMs by fetching the
  /// passphrase (cached or prompted) and decrypting off the UI isolate.
  static Future<List<SSHKeyPair>> _loadKey(
    ServerProfile profile,
    String path, {
    required SshSecrets secrets,
    SecretPrompt? prompt,
  }) async {
    final pem = await File(path).readAsString();
    if (!SSHKeyPair.isEncryptedPem(pem)) {
      return SSHKeyPair.fromPem(pem);
    }
    final keyName = path.split('/').last;
    var phrase = await secrets.passphrase(profile.id);
    if (phrase == null || phrase.isEmpty) {
      phrase = await prompt?.call('Passphrase for $keyName', true);
      if (phrase == null || phrase.isEmpty) {
        throw SshAuthNeeded('Passphrase required for $keyName.');
      }
    }
    try {
      // bcrypt_pbkdf decryption is CPU-heavy — keep it off the UI isolate.
      final keys = await compute(_decrypt, [pem, phrase]);
      await secrets.setPassphrase(profile.id, phrase);
      return keys;
    } catch (_) {
      // Wrong passphrase: drop the bad cached value so the next try re-prompts.
      await secrets.forget(profile.id);
      throw SshAuthNeeded('Wrong passphrase for $keyName.');
    }
  }

  /// Load a key from the in-app vault (KeyStore): the PEM + passphrase live in
  /// the keychain. Decrypts encrypted keys off the UI isolate and caches a
  /// freshly entered passphrase back into the vault.
  static Future<List<SSHKeyPair>> _loadVaultKey(
    String keyId, {
    SecretPrompt? prompt,
  }) async {
    final ks = KeyStore.instance;
    final pem = await ks.rawPem(keyId);
    if (pem == null || pem.isEmpty) {
      throw const SshAuthNeeded('The selected vault key is missing.');
    }
    if (!SSHKeyPair.isEncryptedPem(pem)) {
      return SSHKeyPair.fromPem(pem);
    }
    final label = ks.byId(keyId)?.label ?? 'key';
    var phrase = await ks.passphrase(keyId);
    if (phrase == null || phrase.isEmpty) {
      phrase = await prompt?.call('Passphrase for $label', true);
      if (phrase == null || phrase.isEmpty) {
        throw SshAuthNeeded('Passphrase required for $label.');
      }
    }
    try {
      final keys = await compute(_decrypt, [pem, phrase]);
      await ks.setPassphrase(keyId, phrase);
      return keys;
    } catch (_) {
      await ks.forgetPassphrase(keyId);
      throw SshAuthNeeded('Wrong passphrase for $label.');
    }
  }

  static List<SSHKeyPair> _decrypt(List<String> args) =>
      SSHKeyPair.fromPem(args[0], args[1]);
}
