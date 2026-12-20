import 'package:flutter/material.dart';

/// Text to select and copy that is also plain text to screen readers and
/// browser agents. A bare SelectableText is a nameless field to them: reading
/// the page as text, they never see what is in it.
class ReadableText extends StatelessWidget {
  const ReadableText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
      label: text,
      excludeSemantics: true,
      child: SelectableText(text, style: style));
}
