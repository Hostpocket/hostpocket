// Servers module — paste files to the server. Reads files copied in Finder
// (⌘C puts file URLs on the pasteboard) via super_clipboard, then SFTP-uploads
// them to /tmp. Powers the "paste build here" flow DevOps want.

import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:super_clipboard/super_clipboard.dart';

import '../ssh/ssh_connection.dart';

/// Local file paths currently on the clipboard (empty if none / unsupported).
Future<List<String>> clipboardFilePaths() async {
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) return const [];
  try {
    final reader = await clipboard.read();
    final paths = <String>[];
    for (final item in reader.items) {
      if (item.canProvide(Formats.fileUri)) {
        final uri = await item.readValue(Formats.fileUri);
        final p = uri?.toFilePath();
        if (p != null && p.isNotEmpty) paths.add(p);
      }
    }
    return paths;
  } catch (_) {
    return const [];
  }
}

/// Upload [localPaths] to /tmp on the server; returns the remote paths written.
Future<List<String>> uploadPathsToTmp(
    ServerConnection connection, List<String> localPaths) async {
  final sftp = await connection.sftp();
  final remotes = <String>[];
  for (final lp in localPaths) {
    final f = File(lp);
    if (!await f.exists()) continue;
    final name = lp.split(Platform.pathSeparator).last;
    final remote = '/tmp/$name';
    final rf = await sftp.open(
      remote,
      mode: SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    // SftpFileWriter implements Future — awaiting it waits for the write to
    // finish. (Do NOT capture `.done` off an awaited value; it's null then.)
    await rf.write(f.openRead().cast());
    await rf.close();
    remotes.add(remote);
  }
  return remotes;
}
