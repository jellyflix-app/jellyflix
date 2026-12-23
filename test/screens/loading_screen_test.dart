import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/auth_state.dart';
import 'package:jellyflix/models/screen_paths.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:jellyflix/screens/loading_screen.dart';
import 'package:jellyflix/services/auth_service.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAuthService implements AuthService {
  var ping = Completer<bool?>();
  String? profileId = 'alice';

  @override
  Future<bool?> checkServerReachable({String? profileId}) => ping.future;

  @override
  Future<bool> checkAuthentication() async => true;

  @override
  User? savedProfile() => User(id: 'alice', serverAdress: 'http://server');

  @override
  void updateCurrentProfileId(String? profileId) async =>
      this.profileId = profileId;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeAuthService auth;
  late ProviderContainer container;

  Future<void> answerPing(WidgetTester tester, bool reachable) async {
    auth.ping.complete(reachable);
    await tester.pump();
    await tester.pump();
    auth.ping = Completer();
  }

  /// Opens the loading screen like the profile selection does.
  Future<void> open(WidgetTester tester) async {
    auth = _FakeAuthService();
    container =
        ProviderContainer(overrides: [authProvider.overrideWithValue(auth)]);
    addTearDown(container.dispose);
    container.read(authStateProvider.notifier).state = AuthState.unknown;
    GoRoute page(String path) =>
        GoRoute(path: path, builder: (_, __) => Scaffold(body: Text(path)));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(
          initialLocation: ScreenPaths.loading,
          routes: [
            GoRoute(
                path: ScreenPaths.loading,
                builder: (_, __) => const LoadingScreen()),
            page(ScreenPaths.login),
            page(ScreenPaths.downloads),
          ],
        ),
      ),
    ));
    await tester.pump();
    container.read(updateServerReachableProvider);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  }

  testWidgets('an unreachable server replaces the spinner with a message',
      (tester) async {
    await open(tester);
    await answerPing(tester, false);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text("Server can't be reached"), findsOneWidget);
    expect(find.text('http://server'), findsOneWidget);
  });

  testWidgets('retrying checks again until the server is back', (tester) async {
    await open(tester);
    await answerPing(tester, false);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await answerPing(tester, false);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await answerPing(tester, true);
    expect(container.read(authStateProvider), AuthState.loggedIn);
  });

  testWidgets('downloads can be opened', (tester) async {
    await open(tester);
    await answerPing(tester, false);
    await tester.tap(find.text('Downloads'));
    await tester.pumpAndSettle();
    expect(find.text(ScreenPaths.downloads), findsOneWidget);
  });

  testWidgets('another profile can be picked', (tester) async {
    await open(tester);
    await answerPing(tester, false);
    await tester.tap(find.text('Change Profile'));
    await tester.pumpAndSettle();
    expect(find.text(ScreenPaths.login), findsOneWidget);
    expect(auth.profileId, isNull);
  });
}
