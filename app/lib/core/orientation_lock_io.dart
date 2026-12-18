import 'package:flutter/services.dart';

Future<bool> lockLandscape(bool on) async {
  try {
    await SystemChrome.setPreferredOrientations(on
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight
          ]
        : const []);
    return true;
  } catch (_) {
    return false;
  }
}
