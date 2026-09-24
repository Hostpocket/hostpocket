// Servers module — Editor app: open a remote text file over SFTP, edit it in a
// monospace surface, and save it back. Binary/oversized files are refused
// gracefully rather than mangled. Opened from the Files app or the dock.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../files/sftp_browser.dart';
import 'app_kit.dart';

class EditorApp extends StatefulWidget {
  const EditorApp({super.key, required this.browser, this.path});
  final SftpBrowser browser;

  /// Absolute remote path to edit, or null to show the empty state.
  final String? path;

  @override
  State<EditorApp> createState() => _EditorAppState();
}

class _EditorAppState extends State<EditorApp> {
  final _controller = TextEditingController();
  bool _loading = false;
  bool _dirty = false;
  bool _saving = false;
  String? _error;
  String? _loadedPath;

  static const _maxEditableBytes = 2 * 1024 * 1024; // 2 MiB

  @override
  void initState() {
    super.initState();
    if (widget.path != null) _load(widget.path!);
  }

  @override
  void didUpdateWidget(EditorApp old) {
    super.didUpdateWidget(old);
    if (widget.path != null && widget.path != _loadedPath) {
      _load(widget.path!);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _error = null;
      _loadedPath = path;
    });
    try {
      final bytes = await widget.browser.readFileBytes(path);
      if (bytes.length > _maxEditableBytes) {
        throw 'File is larger than 2 MiB — open it in the terminal instead.';
      }
      if (_looksBinary(bytes)) {
        throw 'This looks like a binary file, not text.';
      }
      _controller.text = utf8.decode(bytes, allowMalformed: true);
      if (mounted) {
        setState(() {
          _loading = false;
          _dirty = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _save() async {
    final path = _loadedPath;
    if (path == null) return;
    setState(() => _saving = true);
    try {
      await widget.browser.writeFileBytes(
          path, Uint8List.fromList(utf8.encode(_controller.text)));
      if (mounted) {
        setState(() {
          _saving = false;
          _dirty = false;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          backgroundColor: T.surfaceRaised,
          content: Text('Saved ${path.split('/').last}',
              style: const TextStyle(color: T.ink, fontSize: 13)),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Save failed: $e';
        });
      }
    }
  }

  static bool _looksBinary(Uint8List bytes) {
    final n = bytes.length < 1024 ? bytes.length : 1024;
    for (var i = 0; i < n; i++) {
      if (bytes[i] == 0) return true; // NUL byte → binary
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.path == null && _loadedPath == null) {
      return const AppState(
        icon: Icons.edit_note_rounded,
        title: 'No file open',
        subtitle: 'Open a text file from the Files app to edit it here.',
      );
    }
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: T.signal),
        ),
      );
    }
    if (_error != null) {
      return AppState(
        icon: Icons.description_outlined,
        title: 'Can\'t edit this file',
        subtitle: _error,
        action: _loadedPath == null
            ? null
            : OutlinedButton(
                onPressed: () => _load(_loadedPath!),
                child: const Text('Retry')),
      );
    }
    return Column(
      children: [
        _bar(),
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: Scrollbar(
            child: TextField(
              controller: _controller,
              onChanged: (_) {
                if (!_dirty) setState(() => _dirty = true);
              },
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: T.mono.copyWith(fontSize: 13, height: 1.45, letterSpacing: 0),
              decoration: const InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: true,
                fillColor: Color(0xFF0C0C10),
                contentPadding: EdgeInsets.all(14),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _bar() {
    final name = (_loadedPath ?? '').split('/').last;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(children: [
        Icon(_dirty ? Icons.circle : Icons.description_rounded,
            size: _dirty ? 9 : 15, color: _dirty ? T.amber : T.inkDim),
        const SizedBox(width: 8),
        Expanded(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T.bodyInk.copyWith(fontSize: 13)),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: (_dirty && !_saving) ? _save : null,
          icon: _saving
              ? const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.save_rounded, size: 15),
          label: const Text('Save'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ]),
    );
  }
}
