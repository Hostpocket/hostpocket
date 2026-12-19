import 'dart:convert';

/// Decodes terminal bytes that arrive in arbitrary chunks. A character cut in
/// half by a chunk boundary is held back until the rest of it arrives, instead
/// of becoming two "�".
class Utf8Stream {
  final _out = StringBuffer();
  late final _in = const Utf8Decoder(allowMalformed: true)
      .startChunkedConversion(StringConversionSink.fromStringSink(_out));

  String add(List<int> bytes) {
    _in.add(bytes);
    final text = _out.toString();
    _out.clear();
    return text;
  }
}
