@TestOn('mac-os')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/bridge/input_shim.dart';
import 'package:tether/core/agent_access.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/channel_binding.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/host/agent_access_service.dart';
import 'package:tether/host/claude_sessions.dart';

import 'power_user_2/fakes.dart';

class Shim implements InputShim {
  final did = <String>[];
  @override
  dynamic noSuchMethod(Invocation i) {
    did.add('${'${i.memberName}'.split('"')[1]} ${i.positionalArguments.where((a) => a is! DisplayRect).join(' ')}');
    return Future<void>.value();
  }
}

/// A chat that answers after a few looks, pausing once mid-answer.
class Chats extends ClaudeSessions {
  final sent = <String>[];
  var rows = <Map<String, dynamic>>[
    {'title': 'Qmin Flutter port', 'state': 'your-turn', 'mtime': 100, 'reply': 'old answer', 'last': 'old answer'}
  ];
  final script = <Map<String, dynamic>>[];
  @override
  Future<List<Map<String, dynamic>>> list() async {
    if (sent.isNotEmpty && script.isNotEmpty) rows = [script.removeAt(0)];
    return rows;
  }

  @override
  Future<void> sendToTerminal(String title, {String? text, String? key}) async => sent.add('$title: $text');
}

class Conn extends FakePeer {
  Conn([this.view = const ChannelBinding(host: 'sha-256 AA', remote: 'sha-256 BB')]);
  final ChannelBinding view;
  @override
  Future<ChannelBinding?> binding() async => view;
  @override
  Future<int> queued(String channel) async => 0;
}

void main() {
  late Directory dir;
  late Shim shim;
  late AgentAccess access;
  late Chats chats;
  final told = <String>[], focused = <String>[], axDid = <String>[];
  var axAnswer = 'unsupported';
  var idleNow = 1e9;
  var frontNow = 'Google Chrome';
  var comesForward = true;
  final activated = <String>[];
  var front = <String, dynamic>{};

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory(Directory.systemTemp.createTempSync('hp-agent').resolveSymbolicLinksSync());
    shim = Shim();
    chats = Chats();
    told.clear();
    axDid.clear();
    axAnswer = 'unsupported';
    idleNow = 1e9;
    frontNow = 'Google Chrome';
    comesForward = true;
    activated.clear();
    focused.clear();
    Map<String, dynamic> e(String kind, String name, double x, double y, [Map<String, dynamic> more = const {}]) =>
        {'kind': kind, 'name': name, 'x': x, 'y': y, 'w': 100.0, 'h': 40.0, ...more};
    front = {'app': 'Google Chrome', 'window': 'Chat', 'items': [
      e('text', 'Send', 10, 10), e('button', 'Send', 670, 430), e('button', 'Send later', 10, 700),
      e('button', 'Delete', 0, 0, {'off': true}), e('field', 'Message Daisy', 10, 500, {'value': 'api_key=sk-abcdefghijklmnopqrstuvwx1234', 'focused': true}),
      e('button', 'Far away', 5000, 10), e('button', 'Reply all', 1, 1), e('button', 'Reply later', 1, 90),
    ]};
    access = AgentAccess(
        server: Uri.parse('ws://127.0.0.1:9/ws'),
        askFor: const Duration(seconds: 5),
        logDir: Directory('${dir.path}/log'),
        reach: AgentReach(
            shim: shim,
            display: () async => const DisplayRect(0, 0, 1440, 900),
            sessions: chats,
            notify: (t) {
              told.add(t);
              return true;
            },
            about: () async => {'name': 'Studio', 'os': 'macos'},
            elements: () async => front,
            windows: () async => [
                  {'app': 'Code', 'path': '/A/Code.app', 'wid': 1, 'title': 'app.dart — shop'},
                  {'app': 'Google Chrome', 'path': '/A/Google Chrome.app', 'wid': 2, 'title': 'Inbox',
                    'tabs': [{'title': 'Inbox'}, {'title': 'Google Chat - Daisy'}]},
                ],
            focus: (w, tab) async => focused.add('${w['wid']} $tab'),
            idle: () async => idleNow,
            frontApp: () async => frontNow,
            activate: (name) async {
              activated.add(name);
              if (comesForward) frontNow = name;
              return true;
            },
            axAct: (ref, action) async {
              axDid.add('$action $ref');
              return axAnswer;
            }));
  });
  tearDown(() async {
    await access.shutdown();
    dir.deleteSync(recursive: true);
  });

  Future<(String, String)> invite(AgentLevel level) async {
    final link = await access.create(name: 'Muse', level: level, lasts: const Duration(hours: 1));
    final [id, secret, ...] = Uri.parse(link).fragment.split('.');
    return (id, secret);
  }

  Future<Map<String, dynamic>> run(String id, String cmd, {num wait = 10}) =>
      access.use(id, 'run', {'command': cmd, 'cwd': dir.path, 'wait': wait});
  Future<AgentAsk> asked() async {
    for (var i = 0; i < 100 && access.state.asks.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return access.state.asks.single;
  }

  test('a plan runs in one call: tools, one batched act, window at the end', () async {
    AgentAccess.recipesFile = '${dir.path}/recipes.json';
    final (id, _) = await invite(AgentLevel.full);
    final r = await access.use(id, 'do', {'plan': '1. switch Google Chat\nkey cmd+l\ntype hello\n- press Send\nwait for Message Daisy'});
    expect(r['done'], isTrue, reason: '${r['log']}');
    expect(focused, ['2 2']);
    expect((r['log'] as List).length, 2); // switch, then one act for the rest
    expect(shim.did.where((d) => d.startsWith('key')).length, 2);
    expect((r['front'] as Map)['app'], 'Google Chrome');
  });

  test('a plan stops at the first failing step and says why', () async {
    final (id, _) = await invite(AgentLevel.full);
    final r = await access.use(id, 'do', {'plan': 'press Nothing like this\ntype never'});
    expect(r['done'], isFalse);
    expect('${r['log']}', contains('FAILED'));
    expect(shim.did.where((d) => d.startsWith('text')), isEmpty);
  });

  test('tell waits for the whole answer, not a half-written one', () async {
    final (id, _) = await invite(AgentLevel.full);
    Map<String, dynamic> row(String state, int m, String reply) =>
        {'title': 'Qmin Flutter port', 'state': state, 'mtime': m, 'reply': reply, 'last': reply.split('\n').first};
    chats.script.addAll([
      row('working', 200, 'old answer'),
      row('your-turn', 300, 'Checking'), // a sentence before a tool call
      row('tool', 400, 'Checking'),
      row('your-turn', 500, 'Where we stand:\n- built\n- 2,400 tests passed'),
      row('your-turn', 500, 'Where we stand:\n- built\n- 2,400 tests passed'),
    ]);
    final r = await access.use(id, 'tell', {'session': 'Qmin Flutter port', 'text': 'Where do we stand?'});
    expect(chats.sent, ['Qmin Flutter port: Where do we stand?']);
    expect(r['state'], 'answered');
    expect(r['answer'], contains('2,400 tests passed'));
  });

  test('reply keeps waiting without sending again; unknown chat is explained', () async {
    final (id, _) = await invite(AgentLevel.full);
    final r = await access.use(id, 'reply', {'session': 'Qmin Flutter port', 'wait': 5});
    expect(chats.sent, isEmpty);
    expect(r['answer'], 'old answer');
    expect(() => access.use(id, 'reply', {'session': 'Nope'}), throwsA(isA<AgentSays>()));
  });

  test('e12 is exact, survives a shifted window, refuses a changed one', () {
    final seen = {2: 'button|Send', 3: 'button|Send later'};
    final now = [
      {'kind': 'button', 'name': 'Send', 'ref': 2},
      {'kind': 'button', 'name': 'Send later', 'ref': 3},
    ];
    expect(AgentAccess.resolveRef(seen, now, 'e3')['name'], 'Send later');
    final shifted = [
      {'kind': 'text', 'name': 'New banner', 'ref': 1},
      {'kind': 'button', 'name': 'Send', 'ref': 3},
      {'kind': 'button', 'name': 'Send later', 'ref': 4},
    ];
    expect(AgentAccess.resolveRef(seen, shifted, 'e2')['ref'], 3);
    expect(() => AgentAccess.resolveRef(seen, [{'kind': 'button', 'name': 'Delete', 'ref': 2}], 'e2'),
        throwsA(isA<AgentSays>()));
    expect(() => AgentAccess.resolveRef(seen, now, 'e9'), throwsA(isA<AgentSays>()));
  });

  test('the agent waits while the owner uses the mouse, then gives up', () async {
    final (id, _) = await invite(AgentLevel.full);
    idleNow = 0.2; // someone is typing right now
    final r = await access.use(id, 'do', {'plan': 'type hello'});
    expect(r['done'], isFalse);
    expect('${r['log']}', contains('owner is using the computer'));
    expect(shim.did.where((d) => d.startsWith('text')), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('typing goes only to the app the agent meant, never another', () async {
    final (id, _) = await invite(AgentLevel.full);
    // open brings an app that stayed behind to the front, then types there
    frontNow = 'Warp';
    var r = await access.use(id, 'do', {'plan': 'switch Google Chat\ntype hello'});
    expect(r['done'], isFalse, reason: 'Chrome did not come forward; Warp is in front');
    expect('${r['log']}', contains('Nothing was typed'));
    expect(shim.did.where((d) => d.startsWith('text')), isEmpty);
    // the owner (or anything) brings Chrome forward: now it types
    frontNow = 'Google Chrome';
    r = await access.use(id, 'do', {'plan': 'switch Google Chat\ntype hello'});
    expect(r['done'], isTrue, reason: '${r['log']}');
    expect(shim.did, contains('text hello'));
  });

  test('an id never carries over to another window in front', () async {
    final (id, _) = await invite(AgentLevel.full);
    front = {'app': 'TextEdit', 'window': 'Untitled', 'items': [
      {'kind': 'checkbox', 'name': 'bold', 'x': 1.0, 'y': 1.0, 'w': 10.0, 'h': 10.0, 'ref': 1},
    ]};
    await access.use(id, 'look', {});
    front = {'app': 'Google Chrome', 'window': 'Netflix', 'items': [
      {'kind': 'checkbox', 'name': 'bold', 'x': 1.0, 'y': 1.0, 'w': 10.0, 'h': 10.0, 'ref': 1},
    ]};
    final r = await access.use(id, 'do', {'plan': 'press e1'});
    expect(r['done'], isFalse);
    // Refused either way: another app in front, or another window.
    expect('${r['log']}', anyOf(contains('Call look again'), contains('Nothing was typed')));
    expect(shim.did.where((d) => d.startsWith('tap')), isEmpty);
    expect(axDid, isEmpty);
  });

  test('press goes straight to the element when the app allows it: no pointer', () async {
    final (id, _) = await invite(AgentLevel.full);
    front = {'app': 'Google Chrome', 'window': 'Chat', 'items': [
      {'kind': 'button', 'name': 'Send', 'x': 670.0, 'y': 430.0, 'w': 100.0, 'h': 40.0, 'ref': 1},
    ]};
    axAnswer = 'ok';
    await access.use(id, 'act', {'steps': [{'press': 'Send'}], 'look': false});
    expect(axDid, ['press 1']);
    expect(shim.did.where((d) => d.startsWith('tap') || d.startsWith('pointerMove')), isEmpty);
    axAnswer = 'unsupported'; // falls back to the pointer
    await access.use(id, 'act', {'steps': [{'press': 'Send'}], 'look': false});
    expect(shim.did.where((d) => d.startsWith('tap')), hasLength(1));
  });

  test('after an action only what changed comes back, and filled text is read back', () async {
    final (id, _) = await invite(AgentLevel.full);
    Map<String, dynamic> it(int ref, String kind, String name, [Map<String, dynamic> more = const {}]) =>
        {'kind': kind, 'name': name, 'x': 10.0, 'y': 10.0 * ref, 'w': 100.0, 'h': 40.0, 'ref': ref, ...more};
    final many = [for (var i = 10; i < 40; i++) it(i, 'text', 'Row $i')];
    front = {'app': 'Google Chrome', 'window': 'Chat', 'items': [
      it(1, 'field', 'To', {'focused': true}), it(2, 'button', 'Send'), ...many,
    ]};
    await access.use(id, 'look', {});
    // typing changes one field: that's all that comes back
    front = {'app': 'Google Chrome', 'window': 'Chat', 'items': [
      it(1, 'field', 'To', {'value': 'Arpit', 'focused': true}), it(2, 'button', 'Send'), ...many,
    ]};
    var r = await access.use(id, 'act', {'steps': [{'fill': 'e1', 'text': 'Arpit'}]});
    final now = r['now'] as Map;
    expect(now['items'], isNull, reason: 'small change: no full list');
    expect('${now['changed']}', contains('= Arpit'));
    expect(now['check'], ['e1 has "Arpit".']);
    // nothing happened: said plainly
    r = await access.use(id, 'act', {'steps': [{'key': 'tab'}]});
    expect((r['now'] as Map)['same'], 'Nothing on screen changed.');
    // text landed wrong: the agent is told
    front = {'app': 'Google Chrome', 'window': 'Chat', 'items': [
      it(1, 'field', 'To', {'value': 'Arp', 'focused': true}), it(2, 'button', 'Send'), ...many,
    ]};
    r = await access.use(id, 'act', {'steps': [{'fill': 'To', 'text': 'Arpit'}]});
    expect('${(r['now'] as Map)['check']}', contains('not "Arpit"'));
    // another window: the whole look
    front = {'app': 'Google Chrome', 'window': 'Inbox', 'items': [it(50, 'button', 'Compose')]};
    r = await access.use(id, 'act', {'steps': [{'key': 'cmd+1'}]});
    expect((r['now'] as Map)['items'], ['e50 button: Compose']);
  });

  test('the owner keeps a link going with Keep; a day ahead they are told', () async {
    final (id, _) = await invite(AgentLevel.full);
    final before = access.state.passes.single.expires;
    access.extend(id);
    final after = access.state.passes.single.expires;
    expect(after.isAfter(before), isTrue);
    expect(after.difference(DateTime.now()).inHours, greaterThanOrEqualTo(167));
    expect(access.state.did.first.what, 'Kept for 7 more days');
  });

  test('any long tool can run in the background and be followed with job', () async {
    final (id, _) = await invite(AgentLevel.full);
    final started = await access.use(id, 'do', {'plan': 'type hello\nwait 1', 'background': true});
    expect(started['job'], 't1');
    var r = await access.use(id, 'job', {'id': 't1', 'wait': 0});
    expect(r['state'], 'running');
    r = await access.use(id, 'job', {'id': 't1', 'wait': 10});
    expect(r['state'], 'done');
    expect((r['result'] as Map)['done'], isTrue);
  });

  test('plans: bad verbs are explained, fill and wait for are read', () {
    expect(() => AgentAccess.parsePlan('fly to the moon'), throwsA(isA<AgentSays>()));
    final s = AgentAccess.parsePlan('fill To = Arpit Jindal\nwait for "Sent"\nopen Google Chrome');
    expect(s[0]['act'], {'fill': 'To', 'text': 'Arpit Jindal'});
    expect(s[1]['act'], {'waitfor': 'Sent'});
    expect(s[2], {'tool': 'open', 'arg': 'Google Chrome'});
  });

  test('press NAME #2 picks the second of several with one name', () {
    final items = [
      {'kind': 'link', 'name': 'Qmin beta', 'y': 1},
      {'kind': 'link', 'name': 'Qmin beta', 'y': 2},
    ];
    expect(AgentAccess.pickItem(items, 'Qmin beta #2')['y'], 2);
    expect(() => AgentAccess.pickItem(items, 'Qmin beta'), throwsA(isA<AgentSays>()));
    expect(() => AgentAccess.pickItem(items, 'Qmin beta #3'), throwsA(isA<AgentSays>()));
  });

  test('url reads the browser address field', () {
    expect(AgentAccess.frontUrl([
      {'kind': 'field', 'name': 'Address and search bar', 'value': 'beta-dashboard.example.com/x'}
    ]), 'beta-dashboard.example.com/x');
    expect(AgentAccess.frontUrl([{'kind': 'button', 'name': 'Send'}]), isNull);
  });

  test('a recipe is saved with the owner\'s yes, then runs filled in', () async {
    AgentAccess.recipesFile = '${dir.path}/recipes.json';
    final (id, _) = await invite(AgentLevel.ask);
    final saving = access.use(id, 'save', {'name': 'Chat Send', 'about': 'Send a text', 'plan': 'switch Google Chat\ntype {text}\npress Send'});
    final a = await asked();
    expect(a.detail, contains('type {text}'));
    access.answer(a.id, yes: true);
    expect((await saving)['saved'], 'chat-send');
    expect(((await access.use(id, 'recipes', {}))['recipes'] as List).single['blanks'], ['text']);
    expect(() => access.use(id, 'recipe', {'name': 'chat-send'}), throwsA(isA<AgentSays>()));
    final running = access.use(id, 'recipe', {'name': 'chat-send', 'with': {'text': 'hi Daisy'}});
    final b = await asked(); // one yes for the whole recipe, not per step
    expect(b.detail, contains('type hi Daisy'));
    access.answer(b.id, yes: true);
    final r = await running;
    expect(r['done'], isTrue, reason: '${r['log']}');
    expect(access.state.asks, isEmpty);
    expect(shim.did, contains('text hi Daisy'));
  });

  test('a harmless command runs at once, with output, exit code and folder', () async {
    final (id, _) = await invite(AgentLevel.ask);
    final r = await run(id, 'pwd; ls nothing-here');
    expect(r['state'], 'done');
    expect(r['output'], contains(dir.path));
    expect(r['output'], contains('No such file'));
    expect(r['exit'], isNot(0));
    expect(access.state.asks, isEmpty);
  });

  test('a changing command waits for the owner, then runs', () async {
    final (id, _) = await invite(AgentLevel.ask);
    final r = await run(id, 'echo hi > made.txt', wait: 0);
    expect(r['state'], 'waiting for approval');
    final a = await asked();
    expect((a.agent, a.detail, a.where, a.always), ('Muse', 'echo hi > made.txt', dir.path, null));
    expect(File('${dir.path}/made.txt').existsSync(), isFalse);
    access.answer(a.id, yes: true);
    final done = await access.use(id, 'job', {'id': r['job'], 'wait': 10});
    expect(done['state'], 'done');
    expect(File('${dir.path}/made.txt').readAsStringSync(), 'hi\n');
    expect(access.state.did.first.outcome, 'ran with your yes');
  });

  test('no means no, and no answer means no', () async {
    final (id, _) = await invite(AgentLevel.ask);
    var r = await run(id, 'touch a', wait: 0);
    access.answer((await asked()).id, yes: false);
    r = await access.use(id, 'job', {'id': r['job'], 'wait': 5});
    expect(r['state'], 'denied');
    r = await run(id, 'touch a', wait: 8); // nobody answers for 5 s
    expect(r['state'], 'denied');
    expect(File('${dir.path}/a').existsSync(), isFalse);
  });

  test('"yes to all" covers that kind only', () async {
    final (id, _) = await invite(AgentLevel.ask);
    final first = run(id, 'mkdir one');
    final a = await asked();
    expect(a.always, 'mkdir');
    access.answer(a.id, yes: true, always: true);
    expect((await first)['state'], 'done');
    expect((await run(id, 'mkdir two'))['state'], 'done');
    expect((await run(id, 'touch x', wait: 0))['state'], 'waiting for approval');
    expect((await run(id, 'mkdir three && rm -r one', wait: 0))['state'], 'waiting for approval');
  });

  test('working freely runs, but risky and private things still ask', () async {
    final (id, _) = await invite(AgentLevel.full);
    expect((await run(id, 'touch free && echo ok'))['output'], 'ok\n');
    expect((await run(id, 'rm -rf free', wait: 0))['state'], 'waiting for approval');
    File('${dir.path}/.env').writeAsStringSync('KEY=1');
    final read = access.use(id, 'read', {'path': '${dir.path}/.env'});
    final priv = access.state.asks.isEmpty ? null : access.state.asks;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final ask = access.state.asks.firstWhere((a) => a.title == 'Read a private file');
    access.answer(ask.id, yes: false);
    await expectLater(read, throwsA(isA<AgentSays>()));
    expect(priv, anything);
  });

  test('a link to a private file does not hide it', () async {
    final (id, _) = await invite(AgentLevel.full);
    File('${dir.path}/.env').writeAsStringSync('KEY=1');
    Link('${dir.path}/notes.txt').createSync('${dir.path}/.env');
    final read = access.use(id, 'read', {'path': '${dir.path}/notes.txt'});
    final a = await asked();
    expect(a.detail, endsWith('/.env'));
    access.answer(a.id, yes: false);
    await expectLater(read, throwsA(isA<AgentSays>()));
  });

  test('stopping ends everything the command started', () async {
    final (id, _) = await invite(AgentLevel.full);
    final r = await run(id, '(sleep 300 & echo \$! > child; sleep 300)', wait: 1.5);
    expect(r['state'], 'running');
    final child = File('${dir.path}/child').readAsStringSync().trim();
    bool alive() => Process.runSync('/bin/kill', ['-0', child]).exitCode == 0;
    expect(alive(), isTrue);
    access.stop(id);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(alive(), isFalse);
    expect(access.state.passes, isEmpty);
    expect(access.state.did.first.what, 'Stopped by you');
  });

  test('long output comes in pages and keeps the end', () async {
    final (id, _) = await invite(AgentLevel.full);
    final r = await run(id, 'for i in {1..30000}; do echo "line \$i"; done');
    expect(r['state'], 'done');
    expect(r['output'], endsWith('line 30000\n'));
    expect(r['note'], isNotNull);
    final start = await access.use(id, 'job', {'id': r['job'], 'since': 0});
    expect(start['output'], startsWith('line 1\n'));
    expect(start['more'], isTrue);
  });

  test('the mouse: positions scale, Hostpocket ignores it, and it stops for the owner', () async {
    final (id, _) = await invite(AgentLevel.full);
    await expectLater(access.use(id, 'act', {'steps': [{'click': [1, 1]}]}), throwsA(isA<AgentSays>()));
    access.debugShot(id, 1000, 500);
    final acting = access.use(id, 'act', {'look': false, 'steps': [{'click': [500, 250]}, {'type': 'hi'}, {'key': 'cmd+shift+g'}]});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(agentActing.value, 1);
    await acting;
    expect(shim.did, ['pointerMove 0.5 0.5', 'tap 0.5 0.5 0', 'text hi', 'key g [meta, shift]', 'key g [meta, shift]']);
    await expectLater(access.use(id, 'act', {'steps': [{'click': [5000, 1]}]}), throwsA(isA<AgentSays>()));
    unawaited(run(id, 'sudo ls', wait: 0));
    await asked();
    await expectLater(access.use(id, 'act', {'steps': [{'click': [1, 1]}]}), throwsA(isA<AgentSays>()));
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(agentActing.value, 0);
  });

  Future<List<int>> key(String secret) async => (await Sha256().hash(utf8.encode('hostpocket-agent|$secret'))).bytes;

  Future<(bool, Conn)> knock(String id, String secret, {ChannelBinding? agentSees}) async {
    final c = Conn();
    final ok = access.admit(id, c);
    Map<String, dynamic>? ch;
    for (var i = 0; i < 50 && ch == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      ch = c.on_(Channels.control, 'auth-challenge').firstOrNull;
    }
    if (ch == null) return (await ok, c);
    final proof = await MasterPassword.proof(await key(secret),
        (agentSees ?? c.view).message('remote', base64Decode(ch['nonce'] as String)));
    c.receive(Channels.control, {'t': 'auth-proof', 'proof': base64Encode(proof)});
    return (await ok, c);
  }

  test('only the right secret over the right connection gets in', () async {
    final (id, secret) = await invite(AgentLevel.ask);
    expect((await knock(id, secret)).$1, isTrue);
    expect(access.state.passes.single.online, isTrue);
    expect((await knock(id, '${secret}x')).$1, isFalse);
    expect(access.state.passes.single.online, isTrue, reason: 'a failed try does not end the good one');
    expect((await knock(id, secret, agentSees: const ChannelBinding(host: 'sha-256 EVIL', remote: 'sha-256 BB'))).$1, isFalse);
    expect((await knock('nope', secret)).$1, isFalse);
    access.stop(id);
    expect((await knock(id, secret)).$1, isFalse);
  });

  test('calls go over the connection in pieces, and survive nonsense', () async {
    final (id, secret) = await invite(AgentLevel.full);
    final (_, c) = await knock(id, secret);
    Future<Map<String, dynamic>> call(String n, Object? args) async {
      final no = '${c.sent.length}';
      c.receive(Channels.agents, {'t': 'call', 'id': no, 'name': n, if (args != null) 'args': args});
      for (var i = 0; i < 300; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final got = c.on_(Channels.agents, 'result').where((m) => m['id'] == no).toList();
        if (got.isNotEmpty && got.length == got.first['of']) {
          return (jsonDecode(got.map((m) => m['s']).join()) as Map).cast<String, dynamic>();
        }
      }
      throw 'no answer to $n';
    }

    expect((await call('status', null))['name'], 'Studio');
    File('${dir.path}/big.txt').writeAsStringSync('é' * 70000);
    final big = await call('read', {'path': '${dir.path}/big.txt'});
    expect(big['next'], 60000);
    expect((await call('nope', {}))['error'], contains('no tool'));
    expect((await call('run', {'command': 7}))['job'], isNotNull);
    expect((await call('act', {'steps': 'x'}))['error'], isNotNull);
    expect((await call('notify', {'text': 'built'}))['sent'], isTrue);
    expect(told, ['Muse: built']);
    // Written down for the owner, secrets hidden.
    await call('run', {'command': 'echo ghp_${'a' * 36}', 'wait': 5});
    expect(File('${dir.path}/log/agent-log.jsonl').readAsStringSync(), isNot(contains('ghp_')));
  });

  test('invitations survive a restart; ended ones do not', () async {
    final (a, _) = await invite(AgentLevel.ask);
    final (b, _) = await invite(AgentLevel.look);
    access.stop(a);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final again = AgentAccess(server: access.server, reach: access.reach);
    await again.start();
    expect([for (final p in again.state.passes) (p.id, p.level)], [(b, AgentLevel.look)]);
    await again.shutdown();
  });

  test('names instead of pixels: look, press, windows, switch', () async {
    final (id, _) = await invite(AgentLevel.full);
    final seen = await access.use(id, 'look', {});
    expect(seen['items'], contains('button: Send later'));
    expect(seen['items'], contains('button: Delete (disabled)'));
    expect('${seen['items']}', isNot(contains('abcdefghijklmnop')), reason: 'keys stay hidden');
    // No screenshot needed, and the button wins over the text on it.
    await access.use(id, 'act', {'look': false, 'steps': [{'press': 'send'}, {'press': 'button: Send later'}, {'type': 'hi'}, {'key': 'enter'}]});
    expect(shim.did.where((d) => d.startsWith('tap')), ['tap 0.5 0.5 0', 'tap ${60 / 1440} ${720 / 900} 0']);
    for (final bad in ['Delete', 'Far away', 'reply', 'nope', '']) {
      await expectLater(access.use(id, 'act', {'look': false, 'steps': [{'press': bad}]}), throwsA(isA<AgentSays>()), reason: bad);
    }
    // Positions still need a picture to count in.
    await expectLater(access.use(id, 'act', {'look': false, 'steps': [{'click': [1, 1]}]}), throwsA(isA<AgentSays>()));

    expect('${(await access.use(id, 'windows', {}))['windows']}', contains('Google Chat - Daisy'));
    await access.use(id, 'switch', {'app': 'code'});
    await access.use(id, 'switch', {'title': 'daisy'});
    expect(focused, ['1 null', '2 2']);
    await expectLater(access.use(id, 'switch', {'app': 'Xcode'}), throwsA(isA<AgentSays>()));
  });

  test('an agent can never press anything in Hostpocket itself', () async {
    final (id, _) = await invite(AgentLevel.full);
    front = {'app': 'Hostpocket', 'own': true, 'items': []};
    await expectLater(access.use(id, 'act', {'look': false, 'steps': [{'press': 'Allow'}]}), throwsA(isA<AgentSays>()));
    await expectLater(access.use(id, 'look', {}), throwsA(isA<AgentSays>()));
    expect(shim.did.where((d) => d.startsWith('tap')), isEmpty);
  });

  test('looking asks first, and the request says what a yes means', () async {
    final (id, _) = await invite(AgentLevel.ask);
    final looking = access.use(id, 'look', {});
    await pumpEventQueue();
    final a = AgentAsk.fromJson(jsonDecode(jsonEncode(access.state.asks.single.toJson())) as Map<String, dynamic>);
    expect(a.means, contains('sees whatever is on the screen'));
    expect(a.alwaysMeans, contains('until this invitation ends'));
    access.answer(a.id, yes: false);
    await expectLater(looking, throwsA(isA<AgentSays>()));

    final run = access.use(id, 'run', {'command': 'git push', 'cwd': dir.path, 'wait': 0});
    await run;
    expect(access.state.asks.single.means, 'Allow runs exactly this command, once, on your computer. It can change things.');
  });
}
