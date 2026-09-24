// Servers module — SFTP browser engine: current directory, listing, history,
// and file operations (list/read/write/rename/mkdir/delete/upload/download)
// over the connection's cached SFTP channel. ChangeNotifier for the Files UI.
//
// All destructive ops go through the SFTP protocol (no shelled-out `rm`), so
// nothing here interpolates a path into a shell command.

import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../ssh/ssh_connection.dart';
import 'file_entry.dart';

class SftpBrowser extends ChangeNotifier {
  SftpBrowser(this.connection);
  final ServerConnection connection;

  String _cwd = '/';
  String _home = '/';
  List<FileEntry> _entries = const [];
  bool _loading = false;
  String? _error;
  bool _showHidden = false;

  final List<String> _back = [];
  final List<String> _forward = [];

  String get cwd => _cwd;
  String get home => _home;
  List<FileEntry> get entries {
    final list = _showHidden
        ? _entries
        : _entries.where((e) => !e.isHidden).toList();
    return List.unmodifiable(list);
  }

  bool get loading => _loading;
  String? get error => _error;
  bool get showHidden => _showHidden;
  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;
  bool get canGoUp => _cwd != '/';

  List<String> get breadcrumb {
    if (_cwd == '/') return const ['/'];
    final parts = _cwd.split('/').where((p) => p.isNotEmpty).toList();
    return ['/', ...parts];
  }

  void toggleHidden() {
    _showHidden = !_showHidden;
    notifyListeners();
  }

  /// Resolve $HOME, then list it. Safe to call once on open.
  Future<void> init() async {
    try {
      final out = (await connection.run('pwd')).trim();
      _home = out.isNotEmpty && out.startsWith('/') ? out : '/';
    } catch (_) {
      _home = '/';
    }
    await navigate(_home, record: false);
  }

  Future<void> navigate(String path, {bool record = true}) async {
    final target = _normalize(path);
    if (record && target != _cwd) {
      _back.add(_cwd);
      _forward.clear();
    }
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final sftp = await connection.sftp();
      final names = await sftp.listdir(target);
      final list = <FileEntry>[];
      for (final n in names) {
        if (n.filename == '.' || n.filename == '..') continue;
        list.add(FileEntry.fromSftpName(n, target));
      }
      list.sort(FileEntry.compare);
      _cwd = target;
      _entries = list;
    } catch (e) {
      _error = 'Could not open $target: ${_short(e)}';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() => navigate(_cwd, record: false);

  Future<void> goUp() async {
    if (!canGoUp) return;
    final parent = _cwd.substring(0, _cwd.lastIndexOf('/'));
    await navigate(parent.isEmpty ? '/' : parent);
  }

  Future<void> goBack() async {
    if (_back.isEmpty) return;
    _forward.add(_cwd);
    final prev = _back.removeLast();
    await navigate(prev, record: false);
  }

  Future<void> goForward() async {
    if (_forward.isEmpty) return;
    _back.add(_cwd);
    final next = _forward.removeLast();
    await navigate(next, record: false);
  }

  /// Open a folder, or follow a symlink that turns out to be a directory.
  Future<bool> openEntry(FileEntry e) async {
    if (e.isDir) {
      await navigate(e.path);
      return true;
    }
    if (e.isSymlink) {
      try {
        final sftp = await connection.sftp();
        await sftp.listdir(e.path); // succeeds only if it resolves to a dir
        await navigate(e.path);
        return true;
      } catch (_) {
        return false; // a file symlink — let the caller open it as a file
      }
    }
    return false;
  }

  Future<Uint8List> readFileBytes(String path) async {
    final sftp = await connection.sftp();
    final f = await sftp.open(path);
    try {
      return await f.readBytes();
    } finally {
      await f.close();
    }
  }

  Future<void> writeFileBytes(String path, Uint8List bytes) async {
    final sftp = await connection.sftp();
    final f = await sftp.open(
      path,
      mode: SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    try {
      await f.writeBytes(bytes);
    } finally {
      await f.close();
    }
  }

  Future<void> mkdir(String name) async {
    final sftp = await connection.sftp();
    await sftp.mkdir(_join(name));
    await refresh();
  }

  Future<void> createFile(String name) async {
    await writeFileBytes(_join(name), Uint8List(0));
    await refresh();
  }

  Future<void> rename(FileEntry e, String newName) async {
    final sftp = await connection.sftp();
    final base = _cwd.endsWith('/') ? _cwd : '$_cwd/';
    await sftp.rename(e.path, '$base$newName');
    await refresh();
  }

  /// Delete a file, or a directory and everything under it (SFTP-native
  /// recursion — never a shelled-out rm). Caller confirms first.
  Future<void> delete(FileEntry e) async {
    final sftp = await connection.sftp();
    await _delete(sftp, e.path, e.isDir);
    await refresh();
  }

  Future<void> _delete(SftpClient sftp, String path, bool isDir) async {
    if (!isDir) {
      await sftp.remove(path);
      return;
    }
    final children = await sftp.listdir(path);
    for (final c in children) {
      if (c.filename == '.' || c.filename == '..') continue;
      final childPath = path.endsWith('/') ? '$path${c.filename}' : '$path/${c.filename}';
      await _delete(sftp, childPath, c.attr.isDirectory);
    }
    await sftp.rmdir(path);
  }

  /// Download [e] to a local file, reporting bytes transferred.
  Future<void> downloadTo(FileEntry e, String localPath,
      {void Function(int received)? onProgress}) async {
    final sftp = await connection.sftp();
    final sink = File(localPath).openWrite();
    await sftp.download(e.path, sink, onProgress: onProgress, closeDestination: true);
  }

  /// Upload a local file into the current directory under [remoteName].
  Future<void> uploadFrom(String localPath, String remoteName) async {
    final sftp = await connection.sftp();
    final f = await sftp.open(
      _join(remoteName),
      mode: SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    await f.write(File(localPath).openRead().cast()); // SftpFileWriter is a Future
    await f.close();
    await refresh();
  }

  String _join(String name) =>
      _cwd.endsWith('/') ? '$_cwd$name' : '$_cwd/$name';

  static String _normalize(String path) {
    if (path.isEmpty) return '/';
    final segments = <String>[];
    for (final part in path.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (segments.isNotEmpty) segments.removeLast();
      } else {
        segments.add(part);
      }
    }
    return '/${segments.join('/')}';
  }

  static String _short(Object e) {
    final s = e.toString();
    if (s.contains('SftpStatusError') && s.contains('No such file')) {
      return 'no such directory';
    }
    if (s.contains('Permission denied')) return 'permission denied';
    return s.length > 80 ? '${s.substring(0, 80)}…' : s;
  }
}
