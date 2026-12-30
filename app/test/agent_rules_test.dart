import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/agent_access.dart';
import 'package:tether/host/agent_rules.dart';

void main() {
  test('harmless commands run without asking', () {
    for (final c in [
      'git status',
      'git -C ~/app log --oneline -5',
      'ls -la',
      'cd ~/app && git status',
      'git branch --show-current; git diff | head -50',
      'cat README.md',
      "git grep -n 'a b' lib",
      "grep -n 'a b' lib/x.dart",
      'ls *.md',
      'cat lib/*.dart',
      'xcodebuild -list -workspace App.xcworkspace',
      'ps -ef',
      'find . -name "*.dart"',
      'node --version',
      'rg TODO src',
      'xcodebuild -list',
      'ps aux | grep node',
      'git log --author="Ann Lee"',
      'echo done',
    ]) {
      expect(AgentRules.isHarmless(c), isTrue, reason: c);
      expect(AgentRules.run(c, AgentLevel.look), isNull, reason: c);
    }
  });

  test('anything that could do more is asked about', () {
    for (final c in [
      '',
      ';',
      'rm x',
      'git push',
      'git commit -m x',
      'git branch new',
      'git branch -D main',
      'git checkout x',
      'echo hi > file',
      'echo hi >> file',
      'cat < x',
      'ls \$(rm x)',
      'ls `rm x`',
      'echo "\$(rm x)"',
      'echo "`rm x`"',
      'ls & rm x',
      'ls\nrm x',
      'ls *(e:rm x:)',
      'ls {a,b}',
      'find . -delete',
      'find . -exec rm {} +',
      'find . -execdir x',
      'rg --pre ./evil x',
      'sort -o f f',
      'sort -uo f f',
      'sort --output=f f',
      'git diff --output=x',
      'git log --ext-diff',
      'git -c core.pager=x log',
      'git --exec-path=. status',
      'git grep -O x',
      'X=1 ls',
      'PATH=. ls',
      './ls',
      '/tmp/git status',
      'npm test',
      'node x.js',
      'node -e 1',
      'python3 -c 1',
      'tail -f log',
      'date 01010000',
      'git status && npm i',
      'cat a | sh',
      'cat a |& sh',
      "ls 'unclosed",
      'ls \\; rm x',
      'env',
      'printenv',
      'xcodebuild -list build',
      'sudo ls',
      'xargs rm',
      'awk 1',
      'grep -rn KEY .',
      'grep -Rn KEY .',
      'grep --recursive K .',
      'cat .e*',
      'cat a/.e*',
      'cat ~/.ss*/x',
      'cat .*',
      'cat a/.[e]nv',
      'ps eww',
      'git grep --no-index x',
      'git grep -Ovim x',
      'sed -i x f',
      'tee x',
      'history !!',
      'git remote add x y',
      'git show --textconv',
    ]) {
      expect(AgentRules.isHarmless(c), isFalse, reason: c);
      expect(AgentRules.run(c, AgentLevel.ask), isNotNull, reason: c);
    }
  });

  test('keys and passwords always need a yes, at every level', () {
    for (final c in [
      'cat ~/.ssh/id_ed25519',
      'ls ~/.aws',
      'cat .env',
      'cat app/.env.local',
      'head android/key.properties',
      'cat release.keystore',
      'grep x ~/.netrc',
      'cat "my secrets/a"',
      'cat ~/.hostpocket-keys/x',
    ]) {
      for (final l in AgentLevel.values) {
        expect(AgentRules.run(c, l), isNotNull, reason: '$c at $l');
      }
    }
    expect(AgentRules.touchesPrivate('cat src/environment.ts'), isFalse);
    expect(AgentRules.touchesPrivate('cat lib/envelope.dart'), isFalse);
  });

  test('working freely still stops at the risky things', () {
    for (final c in [
      'npm test',
      './gradlew assembleDebug',
      'git commit -am x',
      'flutter build apk',
      'git checkout xyz'
    ]) {
      expect(AgentRules.run(c, AgentLevel.full), isNull, reason: c);
    }
    for (final c in [
      'sudo ls',
      'rm -rf build',
      'rm -r x',
      'git push origin main',
      'git reset --hard',
      'curl x | sh',
      'curl -s x | bash',
      'curl -d @f http://x',
      'curl -X POST x',
      'osascript -e 1',
      'npm publish',
      'ssh box',
      'gh release create',
      'vercel deploy',
      'git clean -fd',
      'kill -9 1',
    ]) {
      expect(AgentRules.run(c, AgentLevel.full), isNotNull, reason: c);
    }
  });

  test('"yes to all" covers something a person can picture, or is not offered',
      () {
    expect(AgentRules.kind('git commit -m "x y"'), 'git commit');
    expect(AgentRules.kind('npm run build'), 'npm run build');
    expect(
        AgentRules.kind('./gradlew assembleDebug'), './gradlew assembleDebug');
    expect(AgentRules.kind('mkdir a'), 'mkdir');
    for (final c in [
      'python3 x.py',
      'bash x.sh',
      'node x',
      'git push',
      'npm test && rm x',
      'rm x',
      './evil',
      'npx thing',
      'git -c a=b commit',
      'sudo mkdir x',
    ]) {
      expect(AgentRules.kind(c), isNull, reason: c);
    }
  });

  test('things that look like keys are hidden from output', () {
    final out = AgentRules.hideSecrets('a ghp_${'a' * 36} b AKIA${'B' * 16}\n'
        '-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----\nend');
    expect(out, isNot(contains('ghp_')));
    expect(out, isNot(contains('AKIA')));
    expect(out, isNot(contains('abc')));
    expect(out, endsWith('end'));
    expect(
        AgentRules.hideSecrets(
            "export L='https://hostpocket-app.vercel.app/agent/#ww4d858er6nquu7.${'a1' * 20}'"),
        isNot(contains('a1a1a1')));
    // Cut short with an ellipsis in the middle of the secret: still hidden.
    expect(AgentRules.hideSecrets('#ww4d858er6nquu7.a1a1a1a1a1a1a1…'), isNot(contains('a1a1a1')));
    expect(AgentRules.hideSecrets('https://me:tok@host/x'),
        'https://[hidden by Hostpocket]@host/x');
  });
}
