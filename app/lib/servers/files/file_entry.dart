// Servers module — one immutable entry in an SFTP directory listing, mapped
// from dartssh2's SftpName into clean UI data (name, kind, size, mtime, perms)
// with display helpers. No dartssh2 types leak past this file.

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';

enum FileKind { directory, file, symlink, other }

class FileEntry {
  const FileEntry({
    required this.name,
    required this.path,
    required this.kind,
    this.sizeBytes,
    this.modified,
    this.modeValue,
  });

  final String name;
  final String path; // absolute path on the server
  final FileKind kind;
  final int? sizeBytes;
  final DateTime? modified;
  final int? modeValue;

  bool get isDir => kind == FileKind.directory;
  bool get isSymlink => kind == FileKind.symlink;
  bool get isHidden => name.startsWith('.');

  factory FileEntry.fromSftpName(SftpName n, String parentPath) {
    final attr = n.attr;
    final kind = switch (attr.type) {
      SftpFileType.directory => FileKind.directory,
      SftpFileType.symbolicLink => FileKind.symlink,
      SftpFileType.regularFile => FileKind.file,
      _ => FileKind.other,
    };
    final base = parentPath.endsWith('/') ? parentPath : '$parentPath/';
    return FileEntry(
      name: n.filename,
      path: '$base${n.filename}',
      kind: kind,
      sizeBytes: attr.size,
      modified: attr.modifyTime == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(attr.modifyTime! * 1000),
      modeValue: attr.mode?.value,
    );
  }

  String get sizeLabel {
    if (isDir) return '—';
    final b = sizeBytes;
    if (b == null) return '—';
    if (b < 1024) return '$b B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var size = b / 1024;
    var i = 0;
    while (size >= 1024 && i < units.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(size >= 100 ? 0 : 1)} ${units[i]}';
  }

  String get modifiedLabel {
    final m = modified;
    if (m == null) return '—';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final now = DateTime.now();
    final d = '${months[m.month - 1]} ${m.day.toString().padLeft(2, ' ')}';
    if (m.year == now.year) {
      return '$d ${m.hour.toString().padLeft(2, '0')}:${m.minute.toString().padLeft(2, '0')}';
    }
    return '$d ${m.year}';
  }

  static const _imageExts = {
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico'
  };
  static const _textExts = {
    'txt', 'md', 'markdown', 'log', 'json', 'yaml', 'yml', 'toml', 'ini',
    'conf', 'cfg', 'env', 'sh', 'bash', 'zsh', 'fish', 'py', 'js', 'mjs',
    'cjs', 'ts', 'tsx', 'jsx', 'dart', 'go', 'rs', 'rb', 'php', 'java',
    'kt', 'c', 'h', 'cpp', 'hpp', 'cs', 'swift', 'sql', 'html', 'css',
    'scss', 'xml', 'csv', 'gitignore', 'dockerfile', 'lock', 'properties',
    'service', 'nginx', 'plist'
  };

  String get _ext {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  bool get isImage => _imageExts.contains(_ext);
  bool get isText =>
      _textExts.contains(_ext) ||
      _textExts.contains(name.toLowerCase()) ||
      (!_ext.isNotEmpty && (sizeBytes ?? 0) < 512 * 1024);

  IconData get icon {
    if (isDir) return Icons.folder_rounded;
    if (isSymlink) return Icons.link_rounded;
    if (isImage) return Icons.image_rounded;
    if (isText) return Icons.description_rounded;
    return Icons.insert_drive_file_rounded;
  }

  Color get iconColor {
    if (isDir) return const Color(0xFF5B8CFF);
    if (isSymlink) return const Color(0xFF62E8C9);
    if (isImage) return const Color(0xFF9B62E8);
    return const Color(0xFF8E8E96);
  }

  /// "drwxr-xr-x"-style permission string, or '' when the mode is unknown.
  String get permissions {
    final v = modeValue;
    if (v == null) return '';
    String bit(int mask, String ch) => (v & mask) != 0 ? ch : '-';
    final typeCh = switch (kind) {
      FileKind.directory => 'd',
      FileKind.symlink => 'l',
      _ => '-',
    };
    return typeCh +
        bit(0x100, 'r') + bit(0x80, 'w') + bit(0x40, 'x') +
        bit(0x20, 'r') + bit(0x10, 'w') + bit(0x8, 'x') +
        bit(0x4, 'r') + bit(0x2, 'w') + bit(0x1, 'x');
  }

  /// Sort: directories first, then alphabetical (case-insensitive).
  static int compare(FileEntry a, FileEntry b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}
