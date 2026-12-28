import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:jellyflix/providers/connectivity_provider.dart';
import 'package:jellyflix/providers/router_provider.dart';
import 'package:jellyflix/screens/login_screen.dart';
import 'package:jellyflix/services/auth_service.dart';
import 'package:jellyflix/services/connectivity_service.dart';
import 'package:material_ui/material_ui.dart';

const _address = 'http://typo.server';

class _FakeAuthService implements AuthService {
  _FakeAuthService(this.profiles);

  final List<User> profiles;

  @override
  Future<List<User>> getAllProfiles() async => profiles;

  @override
  Future<User> login(User user) async => throw Exception('no such server');

  @override
  Future<User?> loginByQuickConnect(
    String serverAddress,
    void Function(String) onCode,
    CancelToken token,
  ) async => throw Exception('no such server');

  @override
  Future<bool?> checkServerReachable({String? profileId}) async => null;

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
  }) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWithValue(_FakeAuthService(profiles)),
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
}
