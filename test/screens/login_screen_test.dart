import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:jellyflix/providers/connectivity_provider.dart';
import 'package:jellyflix/providers/router_provider.dart';
import 'package:jellyflix/screens/login_screen.dart';
import 'package:jellyflix/screens/profile_selection_screen.dart';
import 'package:jellyflix/services/auth_service.dart';
import 'package:jellyflix/services/connectivity_service.dart';
import 'package:material_ui/material_ui.dart';

const _address = 'http://typo.server';

class _FakeAuthService implements AuthService {
  _FakeAuthService(this.profiles, {this.signInAs, this.tokenRevoked = false});

  final List<User> profiles;

  /// The profile a sign-in saves. Null makes every sign-in fail.
  final User? signInAs;

  /// Whether the server refuses the saved profile until the next sign-in.
  final bool tokenRevoked;
  bool _signedIn = false;

  /// Takes longer than the page transition, like a real sign-in.
  Future<User> _signIn() async {
    final user = signInAs;
    if (user == null) throw Exception('no such server');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    profiles.add(user);
    _signedIn = true;
    return user;
  }

  @override
  Future<List<User>> getAllProfiles() async => List.of(profiles);

  @override
  Future<User> login(User user) async => _signIn();

  @override
  Future<User?> loginByQuickConnect(
    String serverAddress,
    void Function(String) onCode,
    CancelToken token,
  ) async => _signIn();

  @override
  Future<bool?> checkServerReachable({String? profileId}) {
    // The check after a sign-in never finishes, so /login stays visible.
    if (_signedIn) return Completer<bool?>().future;
    return Future.value(tokenRevoked ? true : null);
  }

  @override
  Future<bool> checkAuthentication() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnectivityService implements ConnectivityService {
  @override
  Future<bool> checkConnectivityOnce() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> open(
    WidgetTester tester, {
    List<User> profiles = const [],
    User? signInAs,
    bool tokenRevoked = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWithValue(
          _FakeAuthService(
            List.of(profiles),
            signInAs: signInAs,
            tokenRevoked: tokenRevoked,
          ),
        ),
        connectivityProvider.overrideWithValue(_FakeConnectivityService()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: container.read(routerProvider).router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The Quick Connect spinner never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> dismissError(WidgetTester tester) async {
    expect(find.textContaining('no such server'), findsOneWidget);
    await tester.tap(find.text('Ok'));
    await settle(tester);
  }

  void expectAddressKept(WidgetTester tester) {
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      _address,
    );
  }

  Future<void> tapAndSettle(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  testWidgets('the address survives a failed password sign-in', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'Password');
    await tester.enterText(find.byType(TextField).first, 'alice');
    await tapAndSettle(tester, 'Login');
    await dismissError(tester);
    await tester.pageBack();
    await settle(tester);
    expectAddressKept(tester);
  });

  testWidgets('the address survives a failed Quick Connect', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'QuickConnect');
    await dismissError(tester);
    expectAddressKept(tester);
  });

  testWidgets('the address survives when adding a profile', (tester) async {
    await open(
      tester,
      profiles: [User(id: 'bob', name: 'bob', serverAdress: 'http://server')],
    );
    await tapAndSettle(tester, 'Add Profile');
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'QuickConnect');
    await dismissError(tester);
    expectAddressKept(tester);
  });

  final alice = User(id: 'alice', name: 'alice', serverAdress: _address);
  final bob = User(id: 'bob', name: 'bob', serverAdress: 'http://server');

  testWidgets('the first Quick Connect sign-in leads to the new profile',
      (tester) async {
    await open(tester, signInAs: alice);
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'QuickConnect');
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(ProfileSelectionScreen), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
  });

  testWidgets('a profile added with Quick Connect is listed', (tester) async {
    await open(tester, profiles: [bob], signInAs: alice);
    await tapAndSettle(tester, 'Add Profile');
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'QuickConnect');
    await tester.pageBack();
    await settle(tester);
    expect(find.text('bob'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
  });

  testWidgets('a profile added with a password is listed', (tester) async {
    // While signed out, the router sends /home back to /login.
    await open(
      tester,
      profiles: [bob],
      signInAs: alice,
      tokenRevoked: true,
    );
    await tapAndSettle(tester, 'Add Profile');
    await tester.enterText(find.byType(TextField), _address);
    await tapAndSettle(tester, 'Password');
    await tester.enterText(find.byType(TextField).first, 'alice');
    await tapAndSettle(tester, 'Login');
    await tester.pageBack();
    await settle(tester);
    expect(find.text('bob'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
  });
}
