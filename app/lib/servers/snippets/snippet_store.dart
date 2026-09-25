// Servers module — Snippets: a reusable, local command library. Save the
// commands you run all the time (generic — your commands, no presets baked in)
// and run them in any server/container context. A snippet can be marked
// read-only (safe) so it still runs in read-only mode; anything else is treated
// as a change (audited, blocked in read-only).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class Snippet {
  const Snippet({
    required this.id,
    required this.name,
    required this.command,
    this.readOnly = false,
  });

  final String id;
  final String name;
  final String command;
  final bool readOnly;

  Snippet copyWith({String? name, String? command, bool? readOnly}) => Snippet(
        id: id,
        name: name ?? this.name,
        command: command ?? this.command,
        readOnly: readOnly ?? this.readOnly,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'command': command, 'readOnly': readOnly};

  factory Snippet.fromJson(Map<String, dynamic> j) => Snippet(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        command: j['command'] as String? ?? '',
        readOnly: j['readOnly'] as bool? ?? false,
      );
}

class SnippetStore extends ChangeNotifier {
  SnippetStore._();
  static final SnippetStore instance = SnippetStore._();

  static const _key = 'tether.snippets.v1';
  static const _uuid = Uuid();

  final List<Snippet> _items = [];
  bool _loaded = false;

  List<Snippet> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is List) {
          _items.addAll(data
              .whereType<Map>()
              .map((m) => Snippet.fromJson(m.cast<String, dynamic>())));
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> add(String name, String command, {bool readOnly = false}) async {
    _items.add(Snippet(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? command.trim() : name.trim(),
      command: command.trim(),
      readOnly: readOnly,
    ));
    await _persist();
  }

  Future<void> update(Snippet s) async {
    final i = _items.indexWhere((e) => e.id == s.id);
    if (i >= 0) _items[i] = s;
    await _persist();
  }

  Future<void> remove(String id) async {
    _items.removeWhere((s) => s.id == id);
    await _persist();
  }

  Future<void> _persist() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(_items.map((s) => s.toJson()).toList()));
    } catch (_) {}
  }
}
