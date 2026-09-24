// Servers module — Files app: a full SFTP browser (favorites sidebar,
// breadcrumb + history nav, search, and open/download/upload/rename/delete/
// new-folder actions) matching ServerUI, in Tether's design language.

import 'dart:io';

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../files/file_entry.dart';
import '../files/sftp_browser.dart';
import 'app_kit.dart';

class FilesApp extends StatefulWidget {
  const FilesApp({super.key, required this.browser, required this.onOpenFile});
  final SftpBrowser browser;
  final void Function(FileEntry) onOpenFile;

  @override
  State<FilesApp> createState() => _FilesAppState();
}

class _FilesAppState extends State<FilesApp> {
  final _search = TextEditingController();
  FileEntry? _selected;

  SftpBrowser get b => widget.browser;

  @override
  void initState() {
    super.initState();
    if (b.entries.isEmpty && b.cwd == '/') {
      b.init();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<FileEntry> get _visible {
    final q = _search.text.trim().toLowerCase();
    final all = b.entries;
    if (q.isEmpty) return all;
    return all.where((e) => e.name.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: b,
      builder: (context, _) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sidebar(),
            const VerticalDivider(width: 1, color: Colors.white10),
            Expanded(
              child: Column(
                children: [
                  _navBar(),
                  _actionBar(),
                  const Divider(height: 1, color: Colors.white10),
                  _listHeader(),
                  Expanded(child: _list()),
                  _statusBar(),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sidebar() {
    final favorites = <(String, IconData, String)>[
      ('Root', Icons.dns_rounded, '/'),
      ('Home', Icons.home_rounded, b.home),
      ('tmp', Icons.access_time_rounded, '/tmp'),
      ('etc', Icons.settings_rounded, '/etc'),
      ('var', Icons.folder_special_rounded, '/var'),
    ];
    return Container(
      width: 152,
      color: Colors.black.withValues(alpha: 0.18),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 8),
            child: Text('FAVORITES', style: T.label.copyWith(fontSize: 9)),
          ),
          for (final f in favorites) _favTile(f.$1, f.$2, f.$3),
        ],
      ),
    );
  }

  Widget _favTile(String label, IconData icon, String path) {
    final active = b.cwd == path;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => b.navigate(path),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        margin: const EdgeInsets.only(bottom: 2),
        decoration: BoxDecoration(
          color: active ? Colors.white.withValues(alpha: 0.08) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Icon(icon, size: 15, color: active ? T.signal : T.inkDim),
          const SizedBox(width: 8),
          Text(label,
              style: T.bodyInk.copyWith(
                  fontSize: 13, color: active ? T.ink : T.inkDim)),
        ]),
      ),
    );
  }

  Widget _navBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(children: [
        _navIcon(Icons.arrow_back_rounded, b.canGoBack, b.goBack),
        _navIcon(Icons.arrow_forward_rounded, b.canGoForward, b.goForward),
        _navIcon(Icons.arrow_upward_rounded, b.canGoUp, b.goUp),
        _navIcon(Icons.home_rounded, true, () => b.navigate(b.home)),
        const SizedBox(width: 8),
        Expanded(child: _breadcrumb()),
        const SizedBox(width: 8),
        SizedBox(
          width: 160,
          height: 30,
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: T.bodyInk.copyWith(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search',
              prefixIcon: const Icon(Icons.search_rounded, size: 16),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 32, minHeight: 30),
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _navIcon(IconData icon, bool enabled, VoidCallback onTap) => IconButton(
        iconSize: 17,
        visualDensity: VisualDensity.compact,
        color: T.inkDim,
        disabledColor: T.inkFaint.withValues(alpha: 0.4),
        onPressed: enabled ? onTap : null,
        icon: Icon(icon),
      );

  Widget _breadcrumb() {
    final crumbs = b.breadcrumb;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      child: Row(children: [
        for (var i = 0; i < crumbs.length; i++) ...[
          if (i > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 2),
              child: Icon(Icons.chevron_right_rounded, size: 15, color: T.inkFaint),
            ),
          InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: () => b.navigate(_pathForCrumb(crumbs, i)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              child: Text(
                i == 0 ? '/' : crumbs[i],
                style: T.bodyInk.copyWith(
                    fontSize: 13,
                    color: i == crumbs.length - 1 ? T.ink : T.inkDim),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  String _pathForCrumb(List<String> crumbs, int i) {
    if (i == 0) return '/';
    return '/${crumbs.sublist(1, i + 1).join('/')}';
  }

  Widget _actionBar() {
    final sel = _selected;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(children: [
        _action('Open', Icons.open_in_new_rounded, sel != null,
            () => _open(sel!)),
        _action('Download', Icons.download_rounded,
            sel != null && !sel.isDir, () => _download(sel!)),
        _action('Upload', Icons.upload_rounded, true, _upload),
        _action('Rename', Icons.drive_file_rename_outline_rounded,
            sel != null, () => _rename(sel!)),
        _action('Delete', Icons.delete_outline_rounded, sel != null,
            () => _delete(sel!), danger: true),
        const Spacer(),
        _action('New folder', Icons.create_new_folder_outlined, true, _mkdir),
        IconButton(
          tooltip: b.showHidden ? 'Hide dotfiles' : 'Show dotfiles',
          iconSize: 16,
          color: b.showHidden ? T.signal : T.inkFaint,
          onPressed: b.toggleHidden,
          icon: const Icon(Icons.visibility_rounded),
        ),
        IconButton(
          tooltip: 'Refresh',
          iconSize: 16,
          color: T.inkDim,
          onPressed: b.refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ]),
    );
  }

  Widget _action(String label, IconData icon, bool enabled, VoidCallback onTap,
      {bool danger = false}) {
    final color = !enabled
        ? T.inkFaint.withValues(alpha: 0.4)
        : (danger ? T.danger : T.inkDim);
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: TextButton.icon(
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, size: 15, color: color),
        label: Text(label,
            style: T.body.copyWith(fontSize: 12.5, color: color)),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  Widget _listHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 16, 6),
      child: Row(children: [
        Expanded(flex: 5, child: Text('NAME', style: T.label.copyWith(fontSize: 9))),
        Expanded(flex: 2, child: Text('SIZE', style: T.label.copyWith(fontSize: 9))),
        Expanded(flex: 3, child: Text('MODIFIED', style: T.label.copyWith(fontSize: 9))),
      ]),
    );
  }

  Widget _list() {
    if (b.loading && b.entries.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: T.signal),
        ),
      );
    }
    if (b.error != null) {
      return AppState(
        icon: Icons.folder_off_rounded,
        title: 'Cannot open this folder',
        subtitle: b.error,
        action: OutlinedButton(onPressed: b.goUp, child: const Text('Go up')),
      );
    }
    final items = _visible;
    if (items.isEmpty) {
      return AppState(
        icon: Icons.folder_open_rounded,
        title: _search.text.isEmpty ? 'Empty folder' : 'No matches',
        subtitle: _search.text.isEmpty ? null : 'Nothing matches "${_search.text}".',
      );
    }
    return ListView.builder(
      itemCount: items.length,
      itemExtent: 34,
      itemBuilder: (_, i) => _row(items[i]),
    );
  }

  Widget _row(FileEntry e) {
    final selected = _selected?.path == e.path;
    return InkWell(
      onTap: () => setState(() => _selected = e),
      onDoubleTap: () => _open(e),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        color: selected ? T.signal.withValues(alpha: 0.14) : null,
        child: Row(children: [
          Expanded(
            flex: 5,
            child: Row(children: [
              Icon(e.icon, size: 16, color: e.iconColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(e.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T.bodyInk.copyWith(fontSize: 13)),
              ),
            ]),
          ),
          Expanded(
            flex: 2,
            child: Text(e.sizeLabel,
                style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
          ),
          Expanded(
            flex: 3,
            child: Text(e.modifiedLabel,
                style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
          ),
        ]),
      ),
    );
  }

  Widget _statusBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      child: Row(children: [
        Text('${_visible.length} items',
            style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
        const Spacer(),
        if (_selected != null && _selected!.permissions.isNotEmpty)
          Text(_selected!.permissions,
              style: T.mono.copyWith(fontSize: 11, color: T.inkFaint, letterSpacing: 0.5)),
      ]),
    );
  }

  Future<void> _open(FileEntry e) async {
    if (e.isDir || e.isSymlink) {
      final opened = await b.openEntry(e);
      if (opened) {
        if (mounted) setState(() => _selected = null);
        return;
      }
    }
    widget.onOpenFile(e); // file — hand off to preview/editor
  }

  Future<void> _download(FileEntry e) async {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    var dir = '$home/Downloads';
    if (!await Directory(dir).exists()) dir = home;
    final dest = '$dir/${e.name}';
    _toast('Downloading ${e.name}…');
    try {
      await b.downloadTo(e, dest);
      if (mounted) _toast('Saved to $dest');
    } catch (err) {
      if (mounted) _toast('Download failed: ${_short(err)}', error: true);
    }
  }

  Future<void> _upload() async {
    final path = await _prompt(
      title: 'Upload a file',
      label: 'Absolute path to a local file',
      hint: '/Users/you/file.txt',
    );
    if (path == null || path.trim().isEmpty) return;
    final local = File(path.trim());
    if (!await local.exists()) {
      if (mounted) _toast('No file at that path', error: true);
      return;
    }
    final name = path.trim().split('/').last;
    _toast('Uploading $name…');
    try {
      await b.uploadFrom(local.path, name);
      if (mounted) _toast('Uploaded $name to ${b.cwd}');
    } catch (err) {
      if (mounted) _toast('Upload failed: ${_short(err)}', error: true);
    }
  }

  Future<void> _rename(FileEntry e) async {
    final name = await _prompt(
        title: 'Rename', label: 'New name', initial: e.name);
    if (name == null || name.trim().isEmpty || name.trim() == e.name) return;
    try {
      await b.rename(e, name.trim());
      if (mounted) setState(() => _selected = null);
    } catch (err) {
      if (mounted) _toast('Rename failed: ${_short(err)}', error: true);
    }
  }

  Future<void> _delete(FileEntry e) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(e.isDir ? 'Delete folder?' : 'Delete file?'),
        content: Text(
          e.isDir
              ? 'Delete "${e.name}" and everything inside it? This cannot be undone.'
              : 'Delete "${e.name}"? This cannot be undone.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await b.delete(e);
      if (mounted) setState(() => _selected = null);
    } catch (err) {
      if (mounted) _toast('Delete failed: ${_short(err)}', error: true);
    }
  }

  Future<void> _mkdir() async {
    final name = await _prompt(title: 'New folder', label: 'Folder name');
    if (name == null || name.trim().isEmpty) return;
    try {
      await b.mkdir(name.trim());
    } catch (err) {
      if (mounted) _toast('Could not create folder: ${_short(err)}', error: true);
    }
  }

  Future<String?> _prompt({
    required String title,
    required String label,
    String? hint,
    String? initial,
  }) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: T.bodyInk,
          decoration: InputDecoration(labelText: label, hintText: hint),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('OK')),
        ],
      ),
    );
  }

  void _toast(String message, {bool error = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(
      duration: Duration(seconds: error ? 4 : 2),
      backgroundColor: error ? const Color(0xFF2A1416) : T.surfaceRaised,
      content: Text(message, style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  static String _short(Object e) {
    final s = e.toString();
    return s.length > 100 ? '${s.substring(0, 100)}…' : s;
  }
}
