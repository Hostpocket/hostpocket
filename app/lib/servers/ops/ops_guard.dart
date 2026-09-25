// Servers module — one gate every server-changing action calls first. If
// read-only ("safe") mode is on, it blocks the action and tells the user where
// to turn it off. Keeps the safety switch honest across the whole app.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import 'ops_settings.dart';

/// True if a mutating action may proceed; otherwise shows a notice and returns
/// false. Call at the top of any action that changes a server.
bool allowMutation(BuildContext context) {
  if (!OpsSettings.instance.readOnly) return true;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
    duration: Duration(seconds: 3),
    backgroundColor: T.surfaceRaised,
    content: Text(
      'Read-only mode is on — turn it off in Audit & Safety to make changes.',
      style: TextStyle(color: T.ink, fontSize: 13),
    ),
  ));
  return false;
}
