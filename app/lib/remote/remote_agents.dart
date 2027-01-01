import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/agent_access.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';

/// The phone's view of the agents on the connected computer. The computer
/// decides; this shows and answers.
class RemoteAgents extends ChangeNotifier implements AgentOwner {
  RemoteAgents(this._peer);
  final PeerSession? Function() _peer;

  AgentState state = const AgentState();

  /// Recipes saved on the computer: {name, about, blanks, plan}. Null until asked.
  List<Map<String, dynamic>>? recipes;
  final _recipeRuns = <String, Completer<Map<String, dynamic>>>{};

  void requestRecipes() => _send({'t': 'aa-recipes'});

  /// Run one now, as the owner. Completes with {ok, log}.
  Future<Map<String, dynamic>> runRecipe(String name, Map<String, String> fill) {
    final c = _recipeRuns[name] = Completer<Map<String, dynamic>>();
    _send({'t': 'aa-recipe-run', 'name': name, 'with': fill});
    return c.future.timeout(const Duration(minutes: 3),
        onTimeout: () => {'ok': false, 'log': ['No answer from the computer.']});
  }
  final _links = <String, Completer<String>>{};

  void _send(Map<String, dynamic> m) => _peer()?.send(Channels.agents, m);
  void refresh() => _send({'t': 'aa-get'});

  /// Requests that were not there before, for an alert.
  List<AgentAsk> receive(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'aa-link':
        final c = _links.remove(m['id']);
        if (c != null && m['link'] is String) c.complete(m['link'] as String);
      case 'aa-recipes':
        recipes = [
          for (final r in (m['recipes'] as List? ?? const []).whereType<Map>())
            r.cast<String, dynamic>()
        ];
        notifyListeners();
      case 'aa-recipe-done':
        _recipeRuns.remove(m['name'])?.complete(m);
      case 'aa-state' when m['s'] is Map:
        final had = {for (final a in state.asks) a.id};
        try {
          state = AgentState.fromJson((m['s'] as Map).cast<String, dynamic>());
        } catch (_) {
          return const [];
        }
        notifyListeners();
        return [
          for (final a in state.asks)
            if (!had.contains(a.id)) a
        ];
    }
    return const [];
  }

  void clear() {
    state = const AgentState();
    notifyListeners();
  }

  @override
  Future<String> create(
      {required String name,
      required AgentLevel level,
      required Duration lasts}) {
    final id = '${Random().nextInt(1 << 31)}', c = Completer<String>();
    _links[id] = c;
    _send({
      't': 'aa-create',
      'id': id,
      'name': name,
      'level': level.name,
      'hours': lasts.inHours
    });
    return c.future
        .timeout(const Duration(seconds: 12))
        .whenComplete(() => _links.remove(id));
  }

  @override
  void stop(String passId) => _send({'t': 'aa-stop', 'id': passId});

  @override
  void extend(String passId) => _send({'t': 'aa-extend', 'id': passId});

  @override
  void answer(String askId, {required bool yes, bool always = false}) {
    _send({'t': 'aa-answer', 'id': askId, 'yes': yes, 'always': always});
    // Gone at once; the computer's next state confirms it.
    state = AgentState(passes: state.passes, did: state.did, asks: [
      for (final a in state.asks)
        if (a.id != askId) a
    ]);
    notifyListeners();
  }
}
