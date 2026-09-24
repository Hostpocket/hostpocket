import 'update_check.dart';

/// Web stub: the PWA self-updates via the service worker on every deploy,
/// so in-app update plumbing is a no-op here.
class LiveUpdate {
  static Future<void> initDesktop() async {}
  static Future<void> installDesktop() async {}
  static Stream<int> installAndroid() async* {
    yield -1;
  }

  static bool get canSelfUpdate => false;
  static String get releasesPage => kReleasesPage;
}
