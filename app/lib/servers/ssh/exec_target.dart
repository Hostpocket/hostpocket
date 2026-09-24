// Servers module — execution context. The same server can run your apps
// directly on the host, under a service user, or (most often here) inside a
// Docker container. An ExecTarget wraps a plain shell command for wherever you
// want it to run, so Processes / Deploy / Terminal stay dynamic and portable
// across servers with different setups.
//
// Safety: container ids and usernames are validated against a strict allowlist
// and the wrapped command is single-quote-escaped, so a target can never be
// used to inject shell.

/// A Docker container discovered on the host via `docker ps`.
class ContainerInfo {
  const ContainerInfo({
    required this.id,
    required this.name,
    required this.image,
    required this.status,
  });

  final String id;
  final String name;
  final String image;
  final String status;

  bool get running => status.toLowerCase().startsWith('up');

  /// Parse `docker ps` lines formatted `id|name|image|status`.
  static List<ContainerInfo> parseList(String out) {
    final list = <ContainerInfo>[];
    for (final line in out.split('\n')) {
      final t = line.trim();
      if (t.isEmpty || !t.contains('|')) continue;
      final parts = t.split('|');
      if (parts.length < 4) continue;
      final id = parts[0].trim();
      if (!_safeId.hasMatch(id)) continue; // ignore anything odd
      list.add(ContainerInfo(
        id: id,
        name: parts[1].trim(),
        image: parts[2].trim(),
        status: parts[3].trim(),
      ));
    }
    return list;
  }
}

enum ExecScope { host, user, container }

/// Where a command runs. Wraps a plain command string for the host, a service
/// user (`sudo -u`), or inside a container (`sudo docker exec`).
class ExecTarget {
  const ExecTarget.host()
      : scope = ExecScope.host,
        user = null,
        containerId = null,
        label = 'Host';

  const ExecTarget.user(String this.user)
      : scope = ExecScope.user,
        containerId = null,
        label = 'as user';

  const ExecTarget.container(String this.containerId, {required this.label})
      : scope = ExecScope.container,
        user = null;

  final ExecScope scope;
  final String? user;
  final String? containerId;
  final String label;

  /// Stable key for persisting the last-used target per server.
  String get persistKey => switch (scope) {
        ExecScope.host => 'host',
        ExecScope.user => 'user:$user',
        ExecScope.container => 'container:$containerId',
      };

  bool get isValid => switch (scope) {
        ExecScope.host => true,
        ExecScope.user => user != null && _safeUser.hasMatch(user!),
        ExecScope.container =>
          containerId != null && _safeId.hasMatch(containerId!),
      };

  /// Wrap [command] (a normal shell command) to run in this context. The
  /// command is single-quote-escaped for user/container scopes; for host it
  /// runs directly in the SSH user's shell.
  String wrap(String command) {
    switch (scope) {
      case ExecScope.host:
        return command;
      case ExecScope.user:
        if (!isValid) return command; // fail closed to host rather than inject
        return 'sudo -n -u $user -i bash -lc ${shq(command)}';
      case ExecScope.container:
        if (!isValid) return command;
        return 'sudo -n docker exec $containerId sh -c ${shq(command)}';
    }
  }

  /// An interactive shell command to *enter* this context in the Terminal
  /// (uses a TTY): `sudo docker exec -it <id> sh` / `sudo -u <u> -i`.
  String? interactiveEnterCommand() {
    switch (scope) {
      case ExecScope.host:
        return null;
      case ExecScope.user:
        return isValid ? 'sudo -i -u $user' : null;
      case ExecScope.container:
        return isValid ? 'sudo docker exec -it $containerId sh' : null;
    }
  }

  /// Single-quote escape for safe embedding in a shell command.
  static String shq(String s) => "'${s.replaceAll("'", r"'\''")}'";
}

final _safeUser = RegExp(r'^[A-Za-z0-9_.\-]+$');
final _safeId = RegExp(r'^[A-Za-z0-9_.\-]+$');
