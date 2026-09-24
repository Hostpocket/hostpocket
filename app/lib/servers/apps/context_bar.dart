// Servers module — execution-context selector. A compact control that lets you
// choose where commands run: the Host, a service user, or a live Docker
// container (discovered dynamically). Shared by Processes, Deploy and Terminal.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';

class ExecContextBar extends StatefulWidget {
  const ExecContextBar({
    super.key,
    required this.connection,
    required this.target,
    required this.onChanged,
    this.loginAs,
  });

  final ServerConnection connection;
  final ExecTarget target;
  final ValueChanged<ExecTarget> onChanged;
  final String? loginAs;

  @override
  State<ExecContextBar> createState() => _ExecContextBarState();
}

class _ExecContextBarState extends State<ExecContextBar> {
  List<ContainerInfo> _containers = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.connection.listContainers();
    if (mounted) {
      setState(() {
        _containers = list;
        _loading = false;
      });
    }
  }

  List<ExecTarget> get _options => [
        const ExecTarget.host(),
        if ((widget.loginAs ?? '').trim().isNotEmpty)
          ExecTarget.user(widget.loginAs!.trim()),
        for (final c in _containers)
          ExecTarget.container(c.id, label: c.name),
      ];

  IconData _iconFor(ExecTarget t) => switch (t.scope) {
        ExecScope.host => Icons.dns_rounded,
        ExecScope.user => Icons.person_rounded,
        ExecScope.container => Icons.inventory_2_rounded,
      };

  String _labelFor(ExecTarget t) => switch (t.scope) {
        ExecScope.host => 'Host',
        ExecScope.user => 'as ${t.user}',
        ExecScope.container => t.label,
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text('RUN IN', style: T.label.copyWith(fontSize: 9)),
      const SizedBox(width: 8),
      Material(
        color: const Color(0xFF1B1B22),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _openMenu,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(_iconFor(t), size: 14, color: T.signal),
              const SizedBox(width: 6),
              Text(_labelFor(t),
                  style: T.bodyInk.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 4),
              Icon(_loading ? Icons.more_horiz_rounded : Icons.expand_more_rounded,
                  size: 15, color: T.inkDim),
            ]),
          ),
        ),
      ),
      if (_containers.isNotEmpty) ...[
        const SizedBox(width: 8),
        Text('${_containers.length} container${_containers.length == 1 ? "" : "s"}',
            style: T.body.copyWith(fontSize: 10, color: T.inkFaint)),
      ],
    ]);
  }

  Future<void> _openMenu() async {
    final options = _options;
    final box = context.findRenderObject() as RenderBox;
    final pos = box.localToGlobal(Offset.zero);
    final selected = await showMenu<int>(
      context: context,
      color: T.surfaceRaised,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy + 30, pos.dx + 260, pos.dy + 400),
      items: [
        for (var i = 0; i < options.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 40,
            child: Row(children: [
              Icon(_iconFor(options[i]), size: 16, color: T.inkDim),
              const SizedBox(width: 10),
              Expanded(
                child: Text(_labelFor(options[i]),
                    style: T.bodyInk.copyWith(fontSize: 13)),
              ),
              if (options[i].persistKey == widget.target.persistKey)
                const Icon(Icons.check_rounded, size: 15, color: T.signal),
            ]),
          ),
        PopupMenuItem<int>(
          value: -1,
          height: 36,
          child: Row(children: const [
            Icon(Icons.refresh_rounded, size: 15, color: T.inkFaint),
            SizedBox(width: 10),
            Text('Rescan containers',
                style: TextStyle(color: T.inkDim, fontSize: 12)),
          ]),
        ),
      ],
    );
    if (selected == null) return;
    if (selected == -1) {
      setState(() => _loading = true);
      await _load();
      return;
    }
    widget.onChanged(options[selected]);
  }
}
