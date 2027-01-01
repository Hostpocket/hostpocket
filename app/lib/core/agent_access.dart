/// Letting an AI agent (Muse, Claude, Codex, …) use this computer.
///
/// Shared by the computer, which enforces everything here, and the phone,
/// which shows it and answers requests. No AI runs inside Hostpocket: an agent
/// connects from wherever it lives, with a link the owner made for it.
library;

import 'package:flutter/foundation.dart' show ValueNotifier;

/// Above zero while an agent moves the mouse or types on this computer.
/// Hostpocket's own window ignores input then (main.dart), so an agent can't
/// press Allow for itself or invite another one.
final agentActing = ValueNotifier<int>(0);

enum AgentLevel {
  look('Look only', 'Reads files and runs harmless checks. Changes nothing.'),
  ask('Ask me first',
      'Checks freely. Anything that changes something waits for your yes.'),
  full('Work freely',
      'Runs what it needs. Risky things still wait for your yes.');

  const AgentLevel(this.label, this.what);
  final String label, what;
  static AgentLevel parse(Object? s) =>
      values.where((v) => v.name == s).firstOrNull ?? ask;
}

/// An agent's permission to connect, without its secret.
class AgentPass {
  AgentPass(
      {required this.id,
      required this.name,
      required this.level,
      required this.expires,
      this.lastSeen,
      this.online = false});
  final String id, name;
  final AgentLevel level;
  final DateTime expires;
  final DateTime? lastSeen;
  final bool online;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'level': level.name,
        'until': expires.millisecondsSinceEpoch,
        if (lastSeen != null) 'seen': lastSeen!.millisecondsSinceEpoch,
        'on': online,
      };
  static AgentPass fromJson(Map<String, dynamic> j) => AgentPass(
        id: '${j['id']}',
        name: '${j['name']}',
        level: AgentLevel.parse(j['level']),
        expires:
            DateTime.fromMillisecondsSinceEpoch((j['until'] as num).toInt()),
        lastSeen: j['seen'] is num
            ? DateTime.fromMillisecondsSinceEpoch((j['seen'] as num).toInt())
            : null,
        online: j['on'] == true,
      );
}

/// Something an agent wants to do that needs a yes.
class AgentAsk {
  AgentAsk(
      {required this.id,
      required this.agent,
      required this.title,
      required this.detail,
      this.where,
      this.always,
      this.why});
  final String id, agent;

  /// "Run a command", "Use the mouse and keyboard", …
  final String title;

  /// Exactly what: the whole command, the whole text.
  final String detail;
  final String? where;

  /// What "yes to all" would cover ("git commit"), or null when only this one
  /// can be allowed.
  final String? always;

  /// Why it needs a yes at all: "It touches keys or passwords."
  final String? why;

  /// What happens after a yes, in one or two plain sentences.
  String get means {
    final yes = switch (title) {
      'Run a command' =>
        'Allow runs exactly this command, once, on your computer.',
      'Read a private file' =>
        '$agent gets to read this file. It may hold keys or passwords.',
      'Change a file' => 'Allow replaces this file with the text above.',
      'Create a file' => 'Allow creates this file on your computer.',
      'See the screen' =>
        '$agent sees whatever is on the screen then, including private things.',
      'Open a web page' => 'Allow opens this page in your browser.',
      'Open an app' => 'Allow opens this app on your computer.',
      'Switch to another window' => 'Allow brings this window to the front.',
      'Use the mouse and keyboard' =>
        'Allow does these steps in the app that is in front. Check for steps '
            'that send, buy or delete something.',
      'Write to Claude Code' =>
        'Allow types this into the session and sends it. Claude Code then acts on it.',
      'Has a question' => '$agent gets your answer and goes on from there.',
      _ => 'Allow lets $agent do this once.',
    };
    return why == null || title == 'Read a private file' ? yes : '$yes $why';
  }

  /// What the third button does.
  String? get alwaysMeans => always == null
      ? null
      : 'Always allow stops asking about $always until this invitation ends.';

  Map<String, dynamic> toJson() => {
        'id': id,
        'agent': agent,
        'title': title,
        'detail': detail,
        if (where != null) 'where': where,
        if (always != null) 'always': always,
        if (why != null) 'why': why,
      };
  static AgentAsk fromJson(Map<String, dynamic> j) => AgentAsk(
        id: '${j['id']}',
        agent: '${j['agent']}',
        title: '${j['title']}',
        detail: '${j['detail']}',
        where: j['where'] as String?,
        always: j['always'] as String?,
        why: j['why'] as String?,
      );
}

/// One line of what agents did.
class AgentDid {
  AgentDid(this.at, this.agent, this.what, this.outcome);
  final DateTime at;
  final String agent, what, outcome;

  Map<String, dynamic> toJson() => {
        'at': at.millisecondsSinceEpoch,
        'agent': agent,
        'what': what,
        'outcome': outcome,
      };
  static AgentDid fromJson(Map<String, dynamic> j) => AgentDid(
      DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
      '${j['agent']}',
      '${j['what']}',
      '${j['outcome']}');
}

/// Everything the owner sees about agents.
class AgentState {
  const AgentState(
      {this.passes = const [], this.asks = const [], this.did = const []});
  final List<AgentPass> passes;
  final List<AgentAsk> asks;
  final List<AgentDid> did; // newest first

  Map<String, dynamic> toJson() => {
        'passes': [for (final p in passes) p.toJson()],
        'asks': [for (final a in asks) a.toJson()],
        'did': [for (final d in did.take(60)) d.toJson()],
      };
  static AgentState fromJson(Map<String, dynamic> j) {
    List<T> all<T>(String k, T Function(Map<String, dynamic>) f) => [
          for (final e in (j[k] as List? ?? const []).whereType<Map>())
            f(e.cast<String, dynamic>())
        ];
    return AgentState(
        passes: all('passes', AgentPass.fromJson),
        asks: all('asks', AgentAsk.fromJson),
        did: all('did', AgentDid.fromJson));
  }
}

/// What the owner can do, on the computer itself or from the phone.
abstract interface class AgentOwner {
  /// Resolves to the link to give to the agent.
  Future<String> create(
      {required String name,
      required AgentLevel level,
      required Duration lasts});
  void stop(String passId);

  /// Same link, 7 more days from now: the agent keeps working, nothing to resend.
  void extend(String passId);
  void answer(String askId, {required bool yes, bool always = false});
}

/// What to paste to the agent along with the link.
String agentInstructions(String link) => '''
You can use my computer through Hostpocket. My link (keep it private):
$link

If you have a terminal, this is the fastest way:
  curl -fsSL https://hostpocket-app.vercel.app/agent/hostpocket.mjs -o hostpocket.mjs
  node hostpocket.mjs '$link' guide
  node hostpocket.mjs '$link' run 'git status' --cwd '~/code/my-app'

If you only have a browser, open the link. It is a plain page with a command box, buttons to open apps and press things by name, and a JavaScript function: await hostpocket.run("git status", {cwd: "~/code/my-app"}).

Read the short guide first. Some commands wait for my approval; keep checking the job until it finishes.''';
