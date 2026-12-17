import 'package:shared_preferences/shared_preferences.dart';

/// Presentation / recording mode: the host stops exposing personal details
/// to the phone (machine hostname, local IP) so screen recordings and demos
/// are safe to publish. Off by default. Turn on:
///   defaults write dev.tether.tether flutter.tether.demo.v1 -bool true
/// then restart the app.
class DemoMode {
  static bool on = false;

  static Future<void> load() async {
    try {
      on = (await SharedPreferences.getInstance()).getBool('tether.demo.v1') ??
          false;
    } catch (_) {
      on = false;
    }
  }
}
