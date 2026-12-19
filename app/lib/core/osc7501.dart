/// OSC 7501 — the open "program status" protocol (as implemented by Herdr,
/// Apache-2.0: herdrdev/herdr src/pane/osc.rs). A program running in a
/// terminal reports its own state in one escape sequence:
///
///   ESC ] 7501 ; state=working:app=claude-code  BEL   (or ESC \)
///
/// States: working · blocked (needs you) · idle · done · error · clear.
/// `ESC ] 7501 ; ?` asks whether the terminal supports it; we answer with the
/// same capability string Herdr does, so tools detect us as compatible.
///
/// Cheap by design: [feed] does one `contains` per output chunk and only
/// parses when a 7501 sequence is actually present (handles sequences split
/// across chunks).
library;

enum ProgramState { working, blocked, idle, done, error }

class ProgramStatus {
  const ProgramStatus(this.state, {this.app, this.kind});
  final ProgramState state;
  final String? app; // e.g. "claude-code"
  final String? kind; // for blocked: permission | question | auth
}

class Osc7501Result {
  Osc7501Result();

  /// Latest report in this chunk: a status, or null for an explicit `clear`.
  /// [hasReport] tells "no report" apart from "clear".
  ProgramStatus? status;
  bool hasReport = false;

  /// Replies to write back to the program (capability answers to `?`).
  final replies = <String>[];
}

class Osc7501 {
  static const _intro = '\x1b]7501;';
  static const capability =
      '\x1b]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth';
  static const _maxPayload = 4096;

  /// Unterminated sequence carried over from the previous chunk.
  String _pending = '';

  Osc7501Result? feed(String chunk) {
    if (_pending.isEmpty && !chunk.contains(_intro)) {
      // Fast path. Keep a possible split intro ("…\x1b]75") for next time.
      final esc = chunk.lastIndexOf('\x1b');
      if (esc >= 0 && esc > chunk.length - _intro.length &&
          _intro.startsWith(chunk.substring(esc))) {
        _pending = chunk.substring(esc);
      }
      return null;
    }
    var text = _pending + chunk;
    _pending = '';
    Osc7501Result? out;
    var i = 0;
    while (true) {
      final start = text.indexOf(_intro, i);
      if (start < 0) {
        // Keep a trailing partial intro, if any.
        final esc = text.lastIndexOf('\x1b');
        if (esc >= i && esc > text.length - _intro.length &&
            _intro.startsWith(text.substring(esc))) {
          _pending = text.substring(esc);
        }
        break;
      }
      final body = start + _intro.length;
      final bel = text.indexOf('\x07', body);
      final st = text.indexOf('\x1b\\', body);
      int end;
      String term;
      if (bel >= 0 && (st < 0 || bel < st)) {
        end = bel;
        term = '\x07';
      } else if (st >= 0) {
        end = st;
        term = '\x1b\\';
      } else {
        // Unterminated: wait for more bytes (bounded).
        final rest = text.substring(start);
        if (rest.length <= _maxPayload + 16) _pending = rest;
        break;
      }
      final payload = text.substring(body, end);
      i = end + term.length;
      out ??= Osc7501Result();
      if (payload == '?') {
        out.replies.add(capability + term);
        continue;
      }
      final parsed = parse(payload);
      if (parsed == null) continue; // invalid: ignored
      out.hasReport = true;
      out.status = parsed.$1;
    }
    return out;
  }

  /// Parses a payload. Returns null when invalid; `(null,)` for `clear`.
  static (ProgramStatus?,)? parse(String payload) {
    if (payload.length > _maxPayload) return null;
    if (payload.codeUnits.any((c) => c < 0x20 || c == 0x7f)) return null;
    String? state, app, kind;
    for (final pair in payload.split(':')) {
      final eq = pair.indexOf('=');
      if (eq < 0) continue;
      final k = pair.substring(0, eq).trim();
      final v = pair.substring(eq + 1).trim();
      if (k.length > 16) return null;
      switch (k) {
        case 'id':
          if (v.isNotEmpty) return null; // child ids: root status only
        case 'state':
          state = v;
        case 'app':
          if (v.length > 32) return null;
          app = v.isEmpty ? null : v;
        case 'kind':
          kind = v.isEmpty ? null : v;
      }
    }
    if (state == 'clear') return (null,);
    final s = switch (state) {
      'working' => ProgramState.working,
      'blocked' => ProgramState.blocked,
      'idle' => ProgramState.idle,
      'done' => ProgramState.done,
      'error' => ProgramState.error,
      _ => null, // missing or unknown state: ignore the report
    };
    if (s == null) return null;
    return (ProgramStatus(s, app: app, kind: kind),);
  }
}
