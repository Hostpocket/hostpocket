import 'dart:typed_data';

/// Phone → computer file transfer, shared by both ends.
///
/// Runs on its own reliable data channel so a 20 MB photo never sits in front
/// of a keystroke or a tap. The receiver acknowledges bytes and the sender
/// keeps at most [window] unacknowledged, so nothing piles up in memory on a
/// slow link.
abstract final class FileMsg {
  static const chunkSize = 16 * 1024;
  static const window = 16 * chunkSize; // 256 KB in flight
  static const maxBytes = 50 * 1024 * 1024;

  static Map<String, dynamic> put(String id, String name, int size) =>
      {'t': 'put', 'id': id, 'name': name, 'size': size};
  static Map<String, dynamic> chunk(String id, int at, String b64) =>
      {'t': 'chunk', 'id': id, 'at': at, 'b': b64};
  static Map<String, dynamic> abort(String id) => {'t': 'abort', 'id': id};

  static Map<String, dynamic> ack(String id, int got) =>
      {'t': 'ack', 'id': id, 'got': got};
  static Map<String, dynamic> done(String id, String path) =>
      {'t': 'done', 'id': id, 'path': path};
  static Map<String, dynamic> error(String id, String message) =>
      {'t': 'err', 'id': id, 'm': message};
}

/// A file the user picked. Read in slices, so it is never loaded whole.
class PickedFile {
  const PickedFile(this.name, this.size, this.read);
  final String name;
  final int size;
  final Future<Uint8List> Function(int start, int end) read;
}

/// Turns an untrusted file name into a safe one: no folders, no leading dots,
/// no shell or Windows special characters, no reserved device names.
String safeFileName(String raw) {
  var n = raw.split(RegExp(r'[/\\]')).last;
  // \p{M}: the vowel signs and accents many scripts are written with.
  n = n.replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}._-]+', unicode: true), '-');
  n = n.replaceAll(RegExp(r'-{2,}'), '-').replaceAll(RegExp(r'^\.+|[.-]+$'), '');
  final dot = n.lastIndexOf('.');
  // A dot far from the end is punctuation ("Invoice No. 42 from …"), not the
  // start of an extension: keep those words.
  final hasExt = dot > 0 && n.length - dot <= 16;
  var stem = hasExt ? n.substring(0, dot) : n;
  final ext = hasExt ? n.substring(dot) : '';
  if (stem.length > 80) {
    // Never end on half of a two-unit character.
    final half = (stem.codeUnitAt(79) & 0xFC00) == 0xD800;
    stem = stem.substring(0, half ? 79 : 80);
  }
  stem = stem.replaceAll(RegExp(r'^[.-]+'), '');
  if (stem.isEmpty) stem = 'file';
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false)
      .hasMatch(stem)) {
    stem = '$stem-file';
  }
  return '$stem$ext';
}

/// Path as one shell word, ready to type at a prompt.
String quotePath(String path, {required bool windows}) {
  if (RegExp(windows ? r'^[\w:\\./-]+$' : r'^[\w./-]+$').hasMatch(path)) {
    return path;
  }
  return windows ? '"$path"' : "'${path.replaceAll("'", r"'\''")}'";
}
