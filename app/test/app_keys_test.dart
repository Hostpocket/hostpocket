import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/viewer/app_keys.dart';

void main() {
  List<String> labels(String bid, [String os = 'macos']) =>
      appKeysFor(bid, os: os).map((k) => k.label).toList();

  test('front app picks its shortcuts', () {
    expect(labels('com.google.Chrome'), contains('Reload'));
    expect(labels('com.apple.Safari'), contains('Address'));
    expect(labels('com.apple.dt.Xcode'), contains('Run'));
    expect(labels('com.microsoft.VSCode'), contains('Commands'));
    expect(
        labels('com.todesktop.230313mzl4w4u92'), contains('Copy')); // unknown
    expect(labels('dev.warp.Warp-Stable'), contains('Stop ⌃C'));
    expect(labels('com.apple.finder'), contains('Go to folder'));
    expect(labels('com.tinyspeck.slackmacgap'), contains('Send'));
  });

  test('Windows and Linux computers get PC keys, no Spotlight', () {
    expect(labels('', 'windows'), isNot(contains('Spotlight')));
    expect(labels('', 'linux'), contains('Switch app'));
  });

  test('unknown app on a Mac: generic keys with Spotlight', () {
    expect(labels(''), contains('Spotlight'));
  });
}
