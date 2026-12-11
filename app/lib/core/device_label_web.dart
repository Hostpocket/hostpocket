import 'package:web/web.dart' as web;

/// Web: derive "<Browser> on <device>" from the user agent, replacing the old
/// hardcoded "Web browser". Examples: "Safari on iPhone", "Chrome on Mac",
/// "Firefox on Windows".
Future<(String, Map<String, String>)> deviceLabel() async {
  final ua = web.window.navigator.userAgent;

  final browser = switch (ua) {
    _ when ua.contains('EdgiOS') || ua.contains('Edg/') => 'Edge',
    _ when ua.contains('CriOS') => 'Chrome',
    _ when ua.contains('FxiOS') => 'Firefox',
    _ when ua.contains('Firefox/') => 'Firefox',
    _ when ua.contains('Chrome/') => 'Chrome',
    _ when ua.contains('Safari/') => 'Safari',
    _ => 'Browser',
  };

  final device = switch (ua) {
    _ when ua.contains('iPhone') => 'iPhone',
    _ when ua.contains('iPad') => 'iPad',
    _ when ua.contains('Android') => 'Android',
    _ when ua.contains('Macintosh') => 'Mac',
    _ when ua.contains('Windows') => 'Windows',
    _ when ua.contains('Linux') => 'Linux',
    _ => 'device',
  };

  // Home-screen PWA runs in standalone display mode — call it out, it's a
  // different install the user may want to recognize in the trust list.
  final standalone =
      web.window.matchMedia('(display-mode: standalone)').matches;
  final name =
      standalone ? 'Hostpocket app on $device' : '$browser on $device';
  return (name, {'os': 'web', 'model': '$browser · $device'});
}
