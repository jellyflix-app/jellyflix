import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Flutter is pinned consistently for local development and CI', () {
    final fvmrc = File('.fvmrc');
    expect(
      fvmrc.existsSync(),
      isTrue,
      reason: 'The project must declare its Flutter SDK version.',
    );
    if (!fvmrc.existsSync()) return;
    final version = (jsonDecode(fvmrc.readAsStringSync()) as Map)['flutter'];
    expect(version, '3.50.2');
    for (final path in [
      '.github/workflows/ci.yml',
      '.github/workflows/deploy.yml',
    ]) {
      final workflow = File(path).readAsStringSync();
      final setups = 'uses: subosito/flutter-action@v2'
          .allMatches(workflow)
          .length;
      final pins = RegExp(r'flutter-version: "([^"]+)"').allMatches(workflow);
      expect(setups, greaterThan(0));
      expect(
        pins.length,
        setups,
        reason: '$path must pin every Flutter setup.',
      );
      expect(pins.map((match) => match.group(1)), everyElement(version));
    }
  });

  test('Tentacle uses the existing Jellyfin 12.0 upstream commit', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('ref: 60cbd67f27fe3261e240c700c7508dd2eaf56fea'));
  });

  test('Apple deployment targets match the supported Flutter OS versions', () {
    final iosProject = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    final iosTargets = RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);')
        .allMatches(iosProject);
    expect(iosTargets, isNotEmpty);
    for (final target in iosTargets) {
      expect(target.group(1), '15.0');
    }
    expect(
      File('ios/Podfile').readAsStringSync(),
      contains("platform :ios, '15.0'"),
    );
    // Flutter manages the embedded framework's minimum OS version itself;
    // the app's deployment target is configured above, not in its old plist.

    final macosProject = File('macos/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    final macosTargets = RegExp(r'MACOSX_DEPLOYMENT_TARGET = ([0-9.]+);')
        .allMatches(macosProject);
    expect(macosTargets, isNotEmpty);
    for (final target in macosTargets) {
      expect(target.group(1), '12.0');
    }
    expect(
      File('macos/Podfile').readAsStringSync(),
      contains("platform :osx, '12.0'"),
    );
  });

  test('Android uses a compatible Gradle, AGP and Kotlin combination', () {
    final settings = File('android/settings.gradle').readAsStringSync();
    expect(settings, contains('version "9.3.1"'));
    expect(settings, contains('version "2.4.20"'));
    final wrapper = File('android/gradle/wrapper/gradle-wrapper.properties')
        .readAsStringSync();
    expect(wrapper, contains('gradle-9.5.0-all.zip'));
  });

  test('Android PNG resources have valid headers for release compilation', () {
    final images = Directory('android/app/src/main/res')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.png'));
    expect(images, isNotEmpty);
    for (final image in images) {
      expect(image.readAsBytesSync().take(8).toList(), [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ], reason: '${image.path} must not be an empty or invalid PNG.');
    }
  });

  test('the web demo uses the current Flutter bootstrap', () {
    final index = File('web/index.html').readAsStringSync();
    expect(index, contains('flutter_bootstrap.js'));
    expect(index, isNot(contains('loadEntrypoint')));
  });
}
