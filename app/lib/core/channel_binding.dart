import 'dart:convert';
import 'dart:typed_data';

/// Ties the password proof to THIS encrypted connection.
///
/// WebRTC encrypts end to end, but each side learns the other's certificate
/// fingerprint through the signaling server. A server that swapped them could
/// sit in the middle and pass the password handshake along. So both sides mix
/// the two fingerprints they actually see into the proof: with anyone in the
/// middle the two views differ and the handshake fails.
class ChannelBinding {
  const ChannelBinding({required this.host, required this.remote});

  /// Certificate fingerprints, as [fingerprints] returns them.
  final String host, remote;
  bool get usable => host.isNotEmpty && remote.isNotEmpty;

  static final _line =
      RegExp(r'^a=fingerprint:(\S+)\s+([0-9A-Fa-f:]+)\s*$', multiLine: true);

  /// Every fingerprint in an SDP, once each, in a fixed order. All of them:
  /// slipping an extra one in must change the result too.
  static String fingerprints(String? sdp) {
    final all = {
      for (final m in _line.allMatches((sdp ?? '').replaceAll('\r', '')))
        '${m.group(1)!.toLowerCase()} ${m.group(2)!.toUpperCase()}',
    }.toList()
      ..sort();
    return all.join(',');
  }

  /// What gets signed. [role] keeps the two directions apart, so one side's
  /// proof can't be sent back as the other's.
  Uint8List message(String role, List<int> nonce) => Uint8List.fromList(utf8
      .encode('hostpocket-auth-2|$role|${base64Encode(nonce)}|$host|$remote'));
}
