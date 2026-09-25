// Servers module — Access Manager people directory. A reusable, local address
// book of developers and their SSH public keys, so granting access is "pick the
// person" rather than "paste a key" every time. Non-secret (public keys only);
// persisted in SharedPreferences.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Accepts the common OpenSSH public-key types. Comment (3rd field) optional.
final RegExp _pubkeyRe = RegExp(
    r'^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-[a-z0-9-]+@openssh\.com|ssh-dss) [A-Za-z0-9+/]+={0,3}( .*)?$');

bool isValidPubKey(String s) => _pubkeyRe.hasMatch(s.trim());

/// Split a public-key line into type / body / comment (best-effort).
({String type, String body, String comment}) parsePubKey(String s) {
  final parts = s.trim().split(RegExp(r'\s+'));
  final type = parts.isNotEmpty ? parts[0] : '';
  final body = parts.length > 1 ? parts[1] : '';
  final comment = parts.length > 2 ? parts.sublist(2).join(' ') : '';
  return (type: type, body: body, comment: comment);
}

/// A short, human-friendly tail of the key body — enough to recognize/match a
/// key without showing the whole thing.
String keyShort(String rawKey) {
  final b = parsePubKey(rawKey).body;
  if (b.length <= 16) return b;
  return '…${b.substring(b.length - 12)}';
}

class Person {
  const Person({
    required this.id,
    required this.name,
    this.email = '',
    this.keys = const [],
  });

  final String id;
  final String name;
  final String email;
  final List<String> keys; // raw authorized_keys lines

  Person copyWith({String? name, String? email, List<String>? keys}) => Person(
        id: id,
        name: name ?? this.name,
        email: email ?? this.email,
        keys: keys ?? this.keys,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'email': email, 'keys': keys};

  factory Person.fromJson(Map<String, dynamic> j) => Person(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
        keys: (j['keys'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class PeopleStore extends ChangeNotifier {
  PeopleStore._();
  static final PeopleStore instance = PeopleStore._();

  static const _key = 'tether.people.v1';
  static const _uuid = Uuid();

  final List<Person> _people = [];
  bool _loaded = false;

  List<Person> get people => List.unmodifiable(_people);
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is List) {
          _people.addAll(data
              .whereType<Map>()
              .map((m) => Person.fromJson(m.cast<String, dynamic>())));
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<Person> addPerson(String name, {String email = '', String? key}) async {
    final p = Person(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'unnamed' : name.trim(),
      email: email.trim(),
      keys: (key != null && key.trim().isNotEmpty) ? [key.trim()] : const [],
    );
    _people.add(p);
    await _persist();
    return p;
  }

  Future<void> addKey(String personId, String key) async {
    final i = _people.indexWhere((p) => p.id == personId);
    if (i < 0) return;
    final k = key.trim();
    if (k.isEmpty || _people[i].keys.contains(k)) return;
    _people[i] = _people[i].copyWith(keys: [..._people[i].keys, k]);
    await _persist();
  }

  Future<void> update(Person p) async {
    final i = _people.indexWhere((e) => e.id == p.id);
    if (i < 0) return;
    _people[i] = p;
    await _persist();
  }

  Future<void> remove(String id) async {
    _people.removeWhere((p) => p.id == id);
    await _persist();
  }

  Future<void> _persist() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(_people.map((p) => p.toJson()).toList()));
    } catch (_) {}
  }
}
