// Servers module — Alerts center: define threshold rules and review the alert
// history. Rules apply to every server the Fleet Monitor is watching. Home-level.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import 'alerts.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  @override
  void initState() {
    super.initState();
    AlertEngine.instance.load();
    AlertEngine.instance.markRead();
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return '${d.inSeconds}s ago';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  Future<void> _ruleDialog([AlertRule? existing]) async {
    var metric = existing?.metric ?? AlertMetric.cpu;
    final threshCtl = TextEditingController(
        text: (existing?.threshold ?? 90).round().toString());
    final forCtl =
        TextEditingController(text: (existing?.forSeconds ?? 60).toString());
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: Text(existing == null ? 'New alert rule' : 'Edit rule'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButton<AlertMetric>(
                value: metric,
                isExpanded: true,
                dropdownColor: T.surfaceRaised,
                underline: const SizedBox.shrink(),
                style: T.bodyInk.copyWith(fontSize: 14),
                items: [
                  for (final m in AlertMetric.values)
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (m) => setInner(() => metric = m ?? AlertMetric.cpu),
              ),
              if (metric != AlertMetric.down) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: threshCtl,
                  keyboardType: TextInputType.number,
                  style: T.bodyInk,
                  decoration: const InputDecoration(labelText: 'Above (threshold)'),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: forCtl,
                keyboardType: TextInputType.number,
                style: T.bodyInk,
                decoration: const InputDecoration(
                    labelText: 'For at least (seconds)',
                    helperText: 'Avoids flapping — must stay breached this long.'),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final thr = double.tryParse(threshCtl.text.trim()) ?? 90;
    final secs = int.tryParse(forCtl.text.trim()) ?? 60;
    if (existing == null) {
      await AlertEngine.instance.addRule(metric, thr, secs);
    } else {
      await AlertEngine.instance.updateRule(
          existing.copyWith(metric: metric, threshold: thr, forSeconds: secs));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: AlertEngine.instance,
            builder: (context, _) => CustomScrollView(slivers: [
              SliverToBoxAdapter(child: _header()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
                  child: _rules(),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 8),
                  child: Text('HISTORY', style: T.label),
                ),
              ),
              _history(),
            ]),
          ),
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
              Text('MONITORING', style: T.label),
              const SizedBox(height: 8),
              Text('Alerts', style: T.display(context, size: 34)),
            ],
          ),
        ),
        FilledButton.icon(
          onPressed: () => _ruleDialog(),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('New rule'),
        ),
      ]),
    );
  }

  Widget _rules() {
    final rules = AlertEngine.instance.rules;
    if (rules.isEmpty) {
      return LiquidGlass(
        radius: 14,
        blur: 16,
        padding: const EdgeInsets.all(18),
        child: Text(
          'No rules yet. Add one (e.g. CPU above 90% for 120s) — it applies to '
          'every server the Fleet Monitor is watching.',
          style: T.body,
        ),
      );
    }
    return Column(
      children: [
        for (final r in rules)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LiquidGlass(
              radius: 12,
              blur: 14,
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              child: Row(children: [
                Switch(
                  value: r.enabled,
                  activeThumbColor: T.signal,
                  onChanged: (v) =>
                      AlertEngine.instance.updateRule(r.copyWith(enabled: v)),
                ),
                Expanded(
                  child: Text(r.description,
                      style: T.bodyInk.copyWith(fontSize: 14)),
                ),
                IconButton(
                  tooltip: 'Edit',
                  iconSize: 15,
                  color: T.inkFaint,
                  onPressed: () => _ruleDialog(r),
                  icon: const Icon(Icons.tune_rounded),
                ),
                IconButton(
                  tooltip: 'Delete',
                  iconSize: 15,
                  color: T.inkFaint,
                  onPressed: () => AlertEngine.instance.removeRule(r.id),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ]),
            ),
          ),
      ],
    );
  }

  Widget _history() {
    final events = AlertEngine.instance.events;
    if (events.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 20, 28, 40),
          child: Center(child: Text('No alerts yet.', style: T.body)),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 40),
      sliver: SliverList.builder(
        itemCount: events.length,
        itemBuilder: (_, i) {
          final e = events[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Icon(
                e.firing
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline_rounded,
                size: 16,
                color: e.firing ? T.danger : T.signal,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(e.text,
                    style: T.body.copyWith(fontSize: 13, color: T.ink)),
              ),
              Text(_ago(e.at),
                  style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
            ]),
          );
        },
      ),
    );
  }
}
