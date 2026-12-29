import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/web_demo_playback_dialog.dart';
import 'package:jellyflix/screens/player_route_fallback.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget app({
    Locale locale = const Locale('en'),
    required Widget home,
  }) {
    return ProviderScope(
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );
  }

  Future<void> openHelper(
    WidgetTester tester, {
    required bool isWeb,
    WebDemoLaunchUrl? launchUrlOverride,
    required void Function(bool) onResult,
  }) async {
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: TextButton(
            onPressed: () async {
              onResult(
                await showWebDemoPlaybackDialogIfWeb(
                  tester.element(find.byType(TextButton)),
                  isWeb: isWeb,
                  launchUrlOverride: launchUrlOverride,
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  test('download URL points at the README download section', () {
    expect(webDemoDownloadUrl,
        'https://github.com/jellyflix-app/jellyflix#download');
  });

  testWidgets('dialog shows demo message and download + close buttons',
      (tester) async {
    var downloaded = false;
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: tester.element(find.byType(TextButton)),
              builder: (_) => WebDemoPlaybackDialog(
                onDownload: () async => downloaded = true,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Web demo'), findsOneWidget);
    expect(
      find.text('Playback is not available in the web demo. Please download '
          'the app to watch Jellyflix.'),
      findsOneWidget,
    );
    expect(find.text('Download the app'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);

    await tester.tap(find.text('Download the app'));
    await tester.pumpAndSettle();
    expect(downloaded, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('close dismisses the dialog without downloading',
      (tester) async {
    var downloaded = false;
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: tester.element(find.byType(TextButton)),
              builder: (_) => WebDemoPlaybackDialog(
                onDownload: () async => downloaded = true,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(downloaded, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('dialog uses German strings in the de locale', (tester) async {
    await tester.pumpWidget(
      app(
        locale: const Locale('de'),
        home: Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: tester.element(find.byType(TextButton)),
              builder: (_) => const WebDemoPlaybackDialog(),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Web-Demo'), findsOneWidget);
    expect(find.text('App herunterladen'), findsOneWidget);
    expect(find.text('Schließen'), findsOneWidget);
  });

  testWidgets('helper does nothing and returns false when not on web',
      (tester) async {
    bool? result;
    await openHelper(tester, isWeb: false, onResult: (value) => result = value);
    expect(result, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('helper shows the dialog and returns true on web',
      (tester) async {
    bool? result;
    await openHelper(
      tester,
      isWeb: true,
      launchUrlOverride: (_) async => true,
      onResult: (value) => result = value,
    );
    expect(result, isNull, reason: 'dialog still open, helper not returned');
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('failed download launch shows a snackbar', (tester) async {
    await openHelper(
      tester,
      isWeb: true,
      launchUrlOverride: (_) async => false,
      onResult: (_) {},
    );
    await tester.tap(find.text('Download the app'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text('Could not open the download page'),
      findsOneWidget,
    );
  });

  testWidgets('route fallback shows the demo dialog on web', (tester) async {
    await tester.pumpWidget(app(home: const PlayerRouteFallback(isWeb: true)));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('route fallback explains a stale link off web', (tester) async {
    await tester.pumpWidget(
      app(home: const PlayerRouteFallback(isWeb: false)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text('This playback link is no longer valid. Please go back and '
          'try again.'),
      findsOneWidget,
    );
  });
}
