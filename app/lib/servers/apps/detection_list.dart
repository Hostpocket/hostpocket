// Servers module — a reusable "probe the server, list what we found" panel.
// Domains and Databases are thin configs over this: they supply a loader that
// runs read-only commands and returns items; this handles loading/error/empty
// states, refresh, and consistent rows.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import 'app_kit.dart';

class DetectionItem {
  const DetectionItem({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle = '',
  });
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
}

class DetectionListView extends StatefulWidget {
  const DetectionListView({
    super.key,
    required this.load,
    required this.emptyIcon,
    required this.emptyTitle,
    this.emptySubtitle,
  });

  final Future<List<DetectionItem>> Function() load;
  final IconData emptyIcon;
  final String emptyTitle;
  final String? emptySubtitle;

  @override
  State<DetectionListView> createState() => _DetectionListViewState();
}

class _DetectionListViewState extends State<DetectionListView> {
  List<DetectionItem>? _items;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.load();
      if (mounted) {
        setState(() {
          _items = items;
          _loading = false;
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

  @override
  Widget build(BuildContext context) {
    return AppBody(
      scroll: false,
      toolbar: Row(children: [
        const Spacer(),
        IconButton(
          tooltip: 'Rescan',
          iconSize: 16,
          color: T.inkDim,
          onPressed: _run,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ]),
      child: _body(),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
      );
    }
    if (_error != null) {
      return AppState(
        icon: Icons.error_outline_rounded,
        title: 'Scan failed',
        subtitle: _error,
        action: OutlinedButton(onPressed: _run, child: const Text('Retry')),
      );
    }
    final items = _items ?? const [];
    if (items.isEmpty) {
      return AppState(
        icon: widget.emptyIcon,
        title: widget.emptyTitle,
        subtitle: widget.emptySubtitle,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
      itemBuilder: (_, i) {
        final it = items[i];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: it.color.withValues(alpha: 0.16),
              ),
              child: Icon(it.icon, size: 18, color: it.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk.copyWith(fontSize: 14)),
                  if (it.subtitle.isNotEmpty)
                    Text(it.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}
