// Servers module — Audit & Safety center: flip the whole app into read-only
// ("safe") mode, and review the accountable log of every change made through
// Tether. Home-level screen.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import 'ops_audit.dart';
import 'ops_settings.dart';

class OpsCenterScreen extends StatefulWidget {
  const OpsCenterScreen({super.key});

  @override
  State<OpsCenterScreen> createState() => _OpsCenterScreenState();
}

class _OpsCenterScreenState extends State<OpsCenterScreen> {
  @override
  void initState() {
    super.initState();
    OpsSettings.instance.load();
    OpsAudit.instance.load();
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return '${d.inSeconds}s ago';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(child: _header()),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 14),
                child: _readOnlyCard(),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 4, 28, 8),
                child: Text('ACTIVITY', style: T.label),
              ),
            ),
            _auditList(),
          ]),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 28, 12),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('AUDIT & SAFETY', style: T.label),
              const SizedBox(height: 8),
              Text('Safety', style: T.display(context, size: 34)),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _readOnlyCard() {
    return AnimatedBuilder(
      animation: OpsSettings.instance,
      builder: (_, __) {
        final ro = OpsSettings.instance.readOnly;
        return LiquidGlass(
          radius: 16,
          blur: 18,
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
          child: Row(children: [
            Icon(ro ? Icons.lock_rounded : Icons.lock_open_rounded,
                color: ro ? T.signal : T.inkDim, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Read-only mode',
                      style: T.bodyInk
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(
                    ro
                        ? 'Every changing action is blocked across all servers.'
                        : 'Turn on to block deploys, kills, restarts and access changes everywhere.',
                    style: T.body.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
            Switch(
              value: ro,
              activeThumbColor: T.signal,
              onChanged: (v) => OpsSettings.instance.setReadOnly(v),
            ),
          ]),
        );
      },
    );
  }

  Widget _auditList() {
    return SliverToBoxAdapter(
      child: AnimatedBuilder(
        animation: OpsAudit.instance,
        builder: (_, __) {
          final entries = OpsAudit.instance.entries;
          if (entries.isEmpty) {
            return const Padding(
              padding: EdgeInsets.fromLTRB(28, 40, 28, 40),
              child: Center(
                child: Text('No actions recorded yet.', style: T.body),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 40),
            child: Column(
              children: [
                for (final e in entries.take(200))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: LiquidGlass(
                      radius: 12,
                      blur: 14,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      child: Row(children: [
                        Icon(
                          e.ok
                              ? Icons.check_circle_outline_rounded
                              : Icons.error_outline_rounded,
                          size: 16,
                          color: e.ok ? T.signal : T.danger,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Text(e.action,
                                    style: T.bodyInk.copyWith(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(width: 8),
                                Text(e.target,
                                    style: T.mono.copyWith(
                                        fontSize: 11, color: T.inkDim)),
                              ]),
                              if (e.detail.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(e.detail,
                                      style: T.body.copyWith(
                                          fontSize: 12, color: T.inkDim)),
                                ),
                            ],
                          ),
                        ),
                        Text(_ago(e.at),
                            style: T.label
                                .copyWith(fontSize: 9, color: T.inkFaint)),
                      ]),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
