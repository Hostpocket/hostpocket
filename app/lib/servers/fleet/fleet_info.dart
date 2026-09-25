// Servers module — Fleet Monitor metric explanations + the info affordance.
// Every metric gets a plain-English "what is this / what does the number mean"
// so numbers are never just hanging on screen. Hover (or long-press) the small
// (i) next to a label to read it.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';

/// Plain-English explanations, keyed by a short metric id.
const Map<String, String> kMetricInfo = {
  'cpu':
      'Share of total CPU capacity in use right now (0–100% across all cores). High and sustained = the box is working hard.',
  'load':
      'Load average over 1, 5 and 15 minutes: the average number of processes wanting to run. Compare to core count — on a 2-core box, ~2.0 means fully busy, above that means work is queuing.',
  'cores': 'Busy percent of each individual CPU core, updated live.',
  'ram':
      'Memory actually in use by apps, out of total. Excludes reclaimable cache, so this is the number that matters for "am I running out of RAM?".',
  'swap':
      'Disk space used as overflow when RAM fills up. Anything above ~0 under load means the box is memory-pressured and getting slow.',
  'cached':
      'RAM the kernel uses to cache files for speed. It looks "used" but is handed back to apps instantly when needed — not a leak.',
  'buffers':
      'RAM holding pending disk writes and metadata. Reclaimable, like cache.',
  'free':
      'Truly idle RAM. A low number is normal on Linux — the kernel prefers to cache rather than waste memory.',
  'shmem': 'Shared memory: tmpfs mounts and inter-process shared segments.',
  'procs': 'Total number of processes currently on the box.',
  'threads': 'Total OS threads across all processes.',
  'uptime': 'How long the server has been running since its last boot.',
  'net':
      'Live data rate in (↓) and out (↑) on this network interface. Data leaving the box (↑) is what cloud providers usually bill for.',
  'disk':
      'Space used out of total on this mounted filesystem. Over ~85% is worth acting on before it fills.',
  'proc_cpu':
      'This process\'s share of CPU. Can exceed 100% — that means it is using more than one core.',
  'proc_mem': 'This process\'s share of total RAM.',
  'rss':
      'Resident memory: the physical RAM this process is actually holding right now.',
  'virtual':
      'Virtual size: the total address space the process has mapped, including reserved and shared regions. Usually much larger than real RAM used.',
  'peakvirtual': 'The largest virtual size the process has reached.',
  'state':
      'What the process is doing: R running, S sleeping (waiting), D in uninterruptible I/O, Z zombie (finished, not reaped), T stopped.',
  'ppid': 'Process ID of this process\'s parent.',
  'nice':
      'Scheduling niceness, -20 (greediest) to 19 (most polite). Higher = yields CPU to others.',
  'priority': 'Kernel scheduling priority (derived from nice).',
  'fds':
      'Open file descriptors: files, sockets and pipes the process holds open. Shows — when the SSH user can\'t read another user\'s process.',
  'usercpu':
      'CPU seconds spent running this process\'s own code (user space).',
  'syscpu':
      'CPU seconds spent in the kernel on this process\'s behalf (syscalls, I/O).',
  'read':
      'Bytes read from storage by this process. Shows — without permission to read another user\'s counters.',
  'written': 'Bytes written to storage by this process.',
  'ctxvol':
      'Voluntary context switches: times the process gave up the CPU on its own (usually waiting for I/O).',
  'ctxinvol':
      'Involuntary context switches: times the scheduler forced it off the CPU. Very high can mean CPU contention.',
};

/// A metric label with a small (i) that reveals a plain-English explanation on
/// hover or tap — so a number is never just hanging there without meaning.
class InfoLabel extends StatelessWidget {
  const InfoLabel(
    this.label, {
    super.key,
    this.infoKey,
    this.info,
    this.color,
    this.fontSize = 9,
  });

  final String label;
  final String? infoKey;
  final String? info;
  final Color? color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final message = info ?? (infoKey != null ? kMetricInfo[infoKey] : null);
    final text = Text(
      label.toUpperCase(),
      style: T.label.copyWith(fontSize: fontSize, color: color ?? T.inkFaint),
    );
    if (message == null) return text;
    return Tooltip(
      message: message,
      preferBelow: true,
      triggerMode: TooltipTriggerMode.tap,
      waitDuration: const Duration(milliseconds: 150),
      showDuration: const Duration(seconds: 10),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.all(12),
      textStyle: const TextStyle(color: T.ink, fontSize: 12, height: 1.45),
      decoration: BoxDecoration(
        color: T.surfaceRaised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: T.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: text),
        const SizedBox(width: 4),
        Icon(Icons.info_outline_rounded,
            size: fontSize + 3, color: T.inkFaint),
      ]),
    );
  }
}
