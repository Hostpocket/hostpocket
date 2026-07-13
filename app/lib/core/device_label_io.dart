import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';

/// Native platforms: a human name + structured meta for the trust list.
/// Examples: ("Aryaman's iPhone", {os: ios, model: iPhone 15 Pro}),
/// ("Aryamans-MacBook-Air", {os: macos, model: MacBookAir10,1}).
Future<(String, Map<String, String>)> deviceLabel() async {
  final info = DeviceInfoPlugin();
  try {
    if (Platform.isIOS) {
      final i = await info.iosInfo;
      // `name` is the user's own device name ("Aryaman's iPhone") on iOS 16+
      // only with the entitlement; falls back to the generic model name.
      final name = i.name.trim().isNotEmpty ? i.name : i.model;
      return (name, {'os': 'ios', 'model': i.utsname.machine});
    }
    if (Platform.isAndroid) {
      final a = await info.androidInfo;
      final name = '${a.manufacturer} ${a.model}'.trim();
      return (name, {'os': 'android', 'model': a.model});
    }
    if (Platform.isMacOS) {
      final m = await info.macOsInfo;
      return (m.computerName, {'os': 'macos', 'model': m.model});
    }
    if (Platform.isWindows) {
      final w = await info.windowsInfo;
      return (w.computerName, {'os': 'windows', 'model': w.productName});
    }
    if (Platform.isLinux) {
      final l = await info.linuxInfo;
      return (Platform.localHostname, {'os': 'linux', 'model': l.prettyName});
    }
  } catch (_) {/* fall through to hostname */}
  return (
    Platform.localHostname,
    {'os': Platform.operatingSystem, 'model': ''},
  );
}
