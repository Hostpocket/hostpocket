import '../core/agent_access.dart';

/// Decides what an agent may do without asking. Pure, so it can be tested hard.
///
/// The safe list is short and strict on purpose: a command counts as harmless
/// only if every part of it is understood. Anything clever (substitutions,
/// redirects, unknown programs or options) is simply asked about.
abstract final class AgentRules {
  /// Null: go ahead. Otherwise why it needs a yes.
  static String? run(String command, AgentLevel level) {
    final private = touchesPrivate(command);
    if (isHarmless(command) && !private) return null;
    if (private) return 'It touches keys or passwords.';
    if (level == AgentLevel.full) {
      return isRisky(command)
          ? 'This can’t be undone, or leaves this computer.'
          : null;
    }
    return 'It can change things.';
  }

  // --- harmless ---------------------------------------------------------------

  static const _plain = {
    'ls',
    'pwd',
    'cd',
    'echo',
    'head',
    'tail',
    'wc',
    'cat',
    'file',
    'stat',
    'du',
    'df',
    'date',
    'whoami',
    'uname',
    'sw_vers',
    'which',
    'grep',
    'diff',
    'ps',
    'basename',
    'dirname',
    'true',
    'uptime',
    'id',
    'arch',
    'cksum',
    'shasum',
  };
  static const _versions = {
    'node',
    'npm',
    'pnpm',
    'yarn',
    'java',
    'javac',
    'flutter',
    'dart',
    'python3',
    'ruby',
    'go',
    'cargo',
    'rustc',
    'xcodebuild',
    'adb',
    'git',
    'pod',
    'swift',
    'docker',
    'gh',
    'brew',
  };
  static const _git = {
    'status',
    'log',
    'diff',
    'show',
    'rev-parse',
    'describe',
    'ls-files',
    'blame',
    'shortlog',
    'branch',
    'remote',
    'grep',
  };

  static bool isHarmless(String command) {
    final parts = _split(command);
    return parts != null && parts.isNotEmpty && parts.every(_harmless);
  }

  static bool _harmless(List<String> w) {
    if (w.isEmpty) return false;
    // A pattern could spell out a hidden file without naming it.
    if (w.any((x) =>
        RegExp(r'[*?\[]').hasMatch(x) && RegExp(r'(^|/)\.[^./]').hasMatch(x) ||
        x.startsWith('.') && RegExp(r'^\.[*?\[]').hasMatch(x) ||
        x.contains('/.*') ||
        x.contains('/.?') ||
        x.contains('/.['))) {
      return false;
    }
    final p = w.first, a = w.sublist(1);
    bool no(bool Function(String) bad) => !a.any(bad);
    if (_versions.contains(p) &&
        a.length == 1 &&
        const {'--version', '-v', '-V', '-version', 'version'}.contains(a[0])) {
      return true;
    }
    switch (p) {
      case 'git':
        return _gitHarmless(a);
      case 'find':
        return no((x) => RegExp(r'^-(exec|ok|delete|fprint|fls)').hasMatch(x));
      case 'rg':
        return no(
            (x) => x.startsWith('--pre') || x.startsWith('--hostname-bin'));
      case 'sort':
        return no((x) =>
            x.startsWith('-o') ||
            x.startsWith('--o') ||
            x.startsWith('--compress') ||
            RegExp(r'^-[a-zA-Z]*o').hasMatch(x));
      case 'tail':
        return no((x) =>
            RegExp(r'^-[a-zA-Z]*[fF]').hasMatch(x) || x.startsWith('--follow'));
      case 'date':
        return no((x) => !x.startsWith('+') && x != '-u');
      case 'file':
        return no((x) => x.startsWith('-C') || x == '--compile');
      case 'xcodebuild':
        // -list, and -project/-workspace with their file. Nothing else.
        return a.contains('-list') &&
            RegExp(r'^( -list| -json| -(project|workspace) [^-]\S*)+$')
                .hasMatch(a.map((x) => ' $x').join());
      case 'ps': // some options print every program's environment
        return a.every(const {'aux', '-ef', '-A', '-e', '-ax', 'ax'}.contains);
      case 'grep': // searching folders would read .env files too: `git grep` doesn't
        return no((x) =>
            RegExp(r'^-[a-zA-Z]*[rRfd]').hasMatch(x) ||
            x.startsWith('--r') ||
            x.startsWith('--d') ||
            x.startsWith('--f'));
    }
    return _plain.contains(p);
  }

  static bool _gitHarmless(List<String> a) {
    var i = 0;
    if (a.length >= 2 && a[0] == '-C') i = 2;
    if (i >= a.length || !_git.contains(a[i])) return false;
    final sub = a[i], rest = a.sublist(i + 1);
    if (rest.any((x) => RegExp(
            r'^(--output|--ext-diff|--textconv|-O|--open-files|--exec|--upload|-c$)')
        .hasMatch(x))) {
      return false;
    }
    if (sub == 'grep' &&
        rest.any((x) =>
            x == '--no-index' ||
            x == '--untracked' ||
            x.startsWith('--no-ex'))) {
      return false;
    }
    if (sub == 'branch') {
      return rest.every((x) => const {
            '-a',
            '-r',
            '-v',
            '-vv',
            '--list',
            '--all',
            '--show-current',
            '--merged',
            '--no-merged'
          }.contains(x));
    }
    if (sub == 'remote') {
      return rest.isEmpty || (rest.length == 1 && rest[0] == '-v');
    }
    return true;
  }

  /// The commands in a line joined by && || ; or |, each as words. Null if the
  /// line has anything whose effect isn't plain to see.
  static List<List<String>>? _split(String line) {
    final out = <List<String>>[[]];
    final word = StringBuffer();
    var inWord = false;
    String? quote;
    void end() {
      if (inWord) out.last.add(word.toString());
      word.clear();
      inWord = false;
    }

    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      final next = i + 1 < line.length ? line[i + 1] : '';
      if (quote == "'") {
        if (c == "'") {
          quote = null;
        } else {
          word.write(c);
        }
        continue;
      }
      // Substitutions work inside double quotes too.
      if (c == r'$' ||
          c == '`' ||
          c == r'\' ||
          c == '\n' ||
          c == '\r' ||
          c == '!') {
        return null;
      }
      if (quote == '"') {
        if (c == '"') {
          quote = null;
        } else {
          word.write(c);
        }
        continue;
      }
      switch (c) {
        case "'" || '"':
          quote = c;
          inWord = true;
        case ' ' || '\t':
          end();
        case '&' when next == '&':
          end();
          out.add([]);
          i++;
        case '|' || ';':
          end();
          out.add([]);
          if (c == '|' && next == '|') i++;
          if (c == '|' && next == '&') return null;
        // Redirects, background jobs, subshells, zsh glob code, assignments.
        case '&' || '<' || '>' || '(' || ')' || '{' || '}' || '#' || '^':
          return null;
        case '=' when out.last.isEmpty:
          return null;
        default:
          word.write(c);
          inWord = true;
      }
    }
    if (quote != null) return null;
    end();
    if (out.last.isEmpty && out.length > 1) out.removeLast(); // trailing ;
    return out;
  }

  // --- private and risky ------------------------------------------------------

  static final _private = RegExp(
      r'(\.ssh\b|\.gnupg|\.aws\b|\.netrc|\.npmrc|\.pypirc|\.kube\b|\.docker/config|'
      r'(^|[/\s"'
      "'"
      r'])\.env(\b|\.)|\.pem\b|\.p12\b|\.p8\b|\.pfx\b|\.jks\b|\.keystore\b|'
      r'\.mobileprovision\b|id_rsa|id_ed25519|keychain|credentials|secrets?\b|key\.properties|'
      r'\.hostpocket|login data|cookies|1password|\bsecurity\s+(find|dump|export))',
      caseSensitive: false);
  static bool touchesPrivate(String text) => _private.hasMatch(text);

  static final _risky = RegExp(
      r'(\bsudo\b|\brm\s+(-\w*[rf]|--)|\brmdir\b|\bmkfs|\bdd\s|\bdiskutil\b|\bshutdown\b|\breboot\b|'
      r'\bgit\s+(push|reset\s+--hard|clean)|--force\b|\bosascript\b|\blaunchctl\b|\bcrontab\b|'
      r'\bchmod\s+-R|\bchown\b|\bkillall\b|\bpkill\b|\bkill\s+-9|'
      r'(curl|wget|base64|nc)\b[^|;&]*\|\s*\w*sh\b|\beval\b|\bssh\b|\bscp\b|\brsync\b|\bnc\b|'
      r'curl\b[^|;&]*(\s-d|\s-F|\s-T|--data|--form|--upload|-X\s*(POST|PUT|DELETE|PATCH))|'
      r'\b(npm|pnpm|yarn|cargo|gem|twine|pod\s+trunk)\s+publish|\bgh\s+(release|pr|repo|api|secret)|'
      r'\b(vercel|firebase|fly|kubectl|terraform|aws|gcloud|az|heroku)\b|\bdefaults\s+(write|delete)|\bmail\b)');
  static bool isRisky(String command) => _risky.hasMatch(command);

  /// What a "yes to all of these" would cover: the program and what it is told
  /// to do, like `npm run` or `flutter build`. Null when it can't be put that
  /// simply, or the program can do anything (an interpreter, a shell).
  static String? kind(String command) {
    final parts = _split(command);
    if (parts == null || parts.length != 1 || parts.first.isEmpty) return null;
    if (isRisky(command) || touchesPrivate(command)) return null;
    final w = parts.first, p = w.first;
    if (p.contains('/') && p != './gradlew') return null;
    const pairs = {
      'git',
      'npm',
      'pnpm',
      'yarn',
      'flutter',
      'dart',
      'cargo',
      'go',
      'swift',
      'pod',
      'brew',
      'docker',
      './gradlew',
      'gradle',
    };
    const alone = {'mkdir', 'touch', 'cp', 'mv', 'open', 'xcodebuild', 'make'};
    if (alone.contains(p)) return p;
    if (!pairs.contains(p) || w.length < 2 || w[1].startsWith('-')) return null;
    // `npm run <script>`: the script matters, not "run".
    if (w[1] == 'run' && w.length > 2) return '$p run ${w[2]}';
    return '$p ${w[1]}';
  }

  // --- what goes back to the agent ---------------------------------------------

  static final _tokens = [
    RegExp(r'(?<=://)[^/\s:@]+:[^/\s@]+(?=@)'),
    RegExp(
        r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)'),
    RegExp(r'\b(AKIA|ASIA)[0-9A-Z]{16}\b'),
    RegExp(r'\bgh[pousr]_[A-Za-z0-9]{30,}\b'),
    RegExp(r'\bgithub_pat_[A-Za-z0-9_]{40,}\b'),
    RegExp(r'\bglpat-[A-Za-z0-9_-]{18,}\b'),
    RegExp(r'\bsk-[A-Za-z0-9_-]{20,}\b'),
    RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}\b'),
    RegExp(r'\bAIza[0-9A-Za-z_-]{35}\b'),
    RegExp(r'\beyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,}'),
    // Hostpocket invitations: id.secret after the #.
    RegExp(r'\b[a-z0-9]{15}\.[a-z0-9]{40}(\.[A-Za-z0-9_-]+)?\b'),
  ];

  /// Hides things that look like keys. A help, not a guarantee.
  static String hideSecrets(String s) {
    for (final t in _tokens) {
      s = s.replaceAll(t, '[hidden by Hostpocket]');
    }
    return s;
  }
}
