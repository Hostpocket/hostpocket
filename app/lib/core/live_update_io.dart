import 'dart:ffi' show Abi;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/foundation.dart';
import 'package:ota_update/ota_update.dart';

import 'update_check.dart';

/// One-tap in-app updates, no store and no manual download/delete/reinstall:
///
///  - macOS / Windows: Sparkle / WinSparkle via auto_updater. The appcast
///    (appcast.xml in the public tether-releases repo) lists each release
///    with an EdDSA signature; Sparkle verifies, downloads, swaps the app
///    bundle and relaunches — the exact mechanism iTerm/Perplexity use.
///  - Android: downloads the APK from GitHub releases INSIDE the app
///    (progress streamed) and hands it to PackageInstaller — one system
///    confirm, installed in place.
///  - iOS: forbidden by the OS — see docs/ONBOARDING-UPDATES-PLAN.md.
class LiveUpdate {
  static const _feeds =
      'https://raw.githubusercontent.com/ggaryaman12/tether-releases/main';

  /// Macs with an Apple chip get a build without the Intel half: a third of
  /// the download. Its own feed, because older versions read the shared one
  /// on both kinds of Mac.
  static String get _feedUrl => Abi.current() == Abi.macosArm64
      ? '$_feeds/appcast-arm64.xml'
      : '$_feeds/appcast.xml';

  /// Call once at startup on desktop hosts. Fail-silent: an update system
  /// must never break the app.
  static Future<void> initDesktop() async {
    if (kIsWeb || !(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await autoUpdater.setFeedURL(_feedUrl);
      // Check daily in the background; UI also offers a manual check.
      await autoUpdater.setScheduledCheckInterval(86400);
    } catch (_) {}
  }

  /// Desktop: open Sparkle's native "install update" flow immediately.
  static Future<void> installDesktop() async {
    try {
      await autoUpdater.checkForUpdates();
    } catch (_) {}
  }

  /// Android: stream of progress 0..100 while the APK downloads, then the
  /// system installer takes over. Emits -1 on error.
  static Stream<int> installAndroid() async* {
    String? apkUrl;
    try {
      final resp = await HttpClient()
          .getUrl(Uri.parse(
              'https://api.github.com/repos/ggaryaman12/tether-releases/releases/latest'))
          .then((r) => r.close());
      final body = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final assets = (json['assets'] as List).cast<Map<String, dynamic>>();
      apkUrl = assets
          .map((a) => a['browser_download_url'] as String)
          .firstWhere((u) => u.endsWith('.apk'), orElse: () => '');
      if (apkUrl.isEmpty) {
        yield -1;
        return;
      }
    } catch (_) {
      yield -1;
      return;
    }
    try {
      await for (final e in OtaUpdate().execute(apkUrl,
          destinationFilename: 'tether-update.apk')) {
        switch (e.status) {
          case OtaStatus.DOWNLOADING:
            yield int.tryParse(e.value ?? '0') ?? 0;
          case OtaStatus.INSTALLING:
            yield 100;
          default:
            if (e.status != OtaStatus.DOWNLOADING &&
                e.status != OtaStatus.INSTALLING) {
              yield -1;
            }
        }
      }
    } catch (_) {
      yield -1;
    }
  }

  /// Where the "update available" card should send the user.
  /// macOS/Windows: Sparkle. Android: in-app APK. iOS/web: releases page.
  static bool get canSelfUpdate =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isAndroid);

  static String get releasesPage => kReleasesPage;
}
