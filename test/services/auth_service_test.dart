import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/auth_service.dart';
import 'package:jellyflix/services/device_info_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../support/memory_database.dart';

class _NetworkTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _QuietLogger extends JfxLogger {
  @override
  void verbose(String message) {}
  @override
  void error(String message, {dynamic error}) {}
}

/// Minimal Jellyfin: knows valid tokens, passwords, and can hold a response.
class _FakeServer {
  _FakeServer(this._server) {
    _server.listen(_handle);
  }

  final HttpServer _server;
  String get url => 'http://127.0.0.1:${_server.port}';

  /// Valid token -> user id.
  final tokens = <String, String>{};

  /// User name -> password. The user id is '<name>-id'.
  final passwords = <String, String>{};

  /// Overrides the status code of a path.
  final status = <String, int>{};

  final requests = <String>[];
  final _held = <String, (Completer<void>, Completer<void>)>{};
  int _issued = 0;
  bool quickConnectApproved = false;

  int count(String path) => requests.where((p) => p == path).length;

  /// Holds the next request to [path]. Returns (arrived, release).
  (Future<void>, void Function()) hold(String path) {
    final arrived = Completer<void>();
    final release = Completer<void>();
    _held[path] = (arrived, release);
    return (arrived.future, release.complete);
  }

  String _issue(String name) {
    // Like Jellyfin: a login revokes the user's other tokens on this device.
    tokens.removeWhere((_, id) => id == '$name-id');
    final token = '$name-new-${++_issued}';
    tokens[token] = '$name-id';
    return token;
  }

  (int, Object?) _respond(String path, String? token, dynamic body) {
    final forced = status[path];
    if (forced != null) return (forced, null);
    Map<String, dynamic> signedIn(String name) => {
          'User': {'Id': '$name-id', 'Name': name},
          'AccessToken': _issue(name),
          'ServerId': 'server-id',
        };
    switch (path) {
      case '/System/Ping':
        return (200, 'Jellyfin Server');
      case '/Users/AuthenticateByName':
        final name = body['Username'] as String;
        if (passwords[name] != body['Pw']) return (401, null);
        return (200, signedIn(name));
      case '/Users/AuthenticateWithQuickConnect':
        return (200, signedIn('quick'));
      case '/QuickConnect/Initiate':
      case '/QuickConnect/Connect':
        return (
          200,
          {
            'Code': '123456',
            'Secret': 'secret',
            'Authenticated': quickConnectApproved,
          }
        );
    }
    final id = tokens[token];
    if (id == null) return (401, null);
    if (path == '/Users/Me') return (200, {'Id': id});
    return (200, {'Items': []});
  }

  Future<void> _handle(HttpRequest request) async {
    final text = await utf8.decoder.bind(request).join();
    final path = request.uri.path;
    requests.add(path);
    final token = RegExp('Token="([^"]*)"')
        .firstMatch(request.headers.value('authorization') ?? '')
        ?.group(1);
    // Decided on arrival, so a held answer can be outdated when it is sent.
    final (code, response) =
        _respond(path, token, text.isEmpty ? null : jsonDecode(text));
    final held = _held.remove(path);
    if (held != null) {
      held.$1.complete();
      await held.$2.future;
    }
    request.response.statusCode = code;
    request.response.headers.contentType = ContentType.json;
    if (response != null) request.response.write(jsonEncode(response));
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  _NetworkTestBinding();
  const deviceChannel = MethodChannel('dev.fluttercommunity.plus/device_info');
  late _FakeServer server;
  late MemoryDatabase db;
  late ApiService api;

  const me = '/Users/Me';
  const passwordLogin = '/Users/AuthenticateByName';

  String profileId(String name) => '$name-id${server.url}';

  void addProfile(String name, {String? password}) {
    db.values[profileId(name)] = User(
      id: '$name-id',
      name: name,
      serverAdress: server.url,
      token: '$name-token',
      password: password,
    );
    if (password != null) server.passwords[name] = password;
  }

  String? savedToken(String name) =>
      (db.values[profileId(name)] as User?)?.token;

  /// The constructor starts a check of the current profile by itself.
  AuthService startApp({String? current}) {
    if (current != null) db.values['currentProfileId'] = profileId(current);
    return AuthService(
        apiService: api, databaseService: db, logger: _QuietLogger());
  }

  void pickProfile(AuthService auth, String name) {
    auth.logout();
    auth.updateCurrentProfileId(profileId(name));
  }

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Jellyflix',
      packageName: 'com.ambark.jellyflix',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      deviceChannel,
      (_) async => {
        'computerName': 'test',
        'hostName': 'test',
        'arch': 'arm64',
        'model': 'test-device',
        'kernelVersion': 'test',
        'osRelease': 'test',
        'majorVersion': 15,
        'minorVersion': 0,
        'patchVersion': 0,
        'activeCPUs': 1,
        'memorySize': 1024,
        'cpuFrequency': 1000,
        'systemGUID': 'test-device-id',
      },
    );
    server =
        _FakeServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    db = MemoryDatabase();
    DeviceInfoService.resetCache();
    api = ApiService(
      logger: _QuietLogger(),
      deviceInfoService: DeviceInfoService(settings: MemoryDatabase()),
    );
  });

  tearDown(() async {
    await server.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceChannel, null);
  });

  group('rejected token', () {
    test('without a saved password signs out and keeps the profile', () async {
      addProfile('alice');
      final auth = startApp(current: 'alice');
      expect(await auth.checkAuthentication(), isFalse);
      expect(auth.currentProfile, isNull);
      expect(savedToken('alice'), 'alice-token');
      expect(auth.currentProfileid(), profileId('alice'));
    });

    test('with a saved password signs in again', () async {
      addProfile('alice', password: 'pw');
      final auth = startApp(current: 'alice');
      expect(await auth.checkAuthentication(), isTrue);
      expect(savedToken('alice'), 'alice-new-1');
      expect(auth.currentProfile!.token, 'alice-new-1');
    });

    for (final code in [401, 403]) {
      test('signs out when the saved password gets a $code', () async {
        addProfile('alice', password: 'pw');
        server.status[passwordLogin] = code;
        final auth = startApp(current: 'alice');
        expect(await auth.checkAuthentication(), isFalse);
        expect(auth.currentProfile, isNull);
        expect(db.values, contains(profileId('alice')));
      });
    }

    for (final (reason, path) in [
      ('the server cannot be pinged', '/System/Ping'),
      ('the login fails with a server error', passwordLogin),
    ]) {
      test('keeps the session when $reason, and recovers', () async {
        addProfile('alice', password: 'pw');
        server.status[path] = 503;
        final auth = startApp(current: 'alice');
        expect(await auth.checkAuthentication(), isTrue);
        expect(auth.currentProfile!.id, 'alice-id');

        server.status.clear();
        expect(await auth.checkAuthentication(), isTrue);
        expect(auth.currentProfile!.token, 'alice-new-1');
      });
    }
  });

  test('keeps the session when the token cannot be verified', () async {
    addProfile('alice');
    server.status[me] = 503;
    final auth = startApp(current: 'alice');
    expect(await auth.checkAuthentication(), isTrue);
    expect(auth.currentProfile!.id, 'alice-id');
  });

  group('one check at a time', () {
    test('concurrent callers share one check and one login', () async {
      addProfile('alice', password: 'pw');
      final auth = startApp(current: 'alice');
      expect(
        await Future.wait([
          auth.checkAuthentication(),
          auth.checkAuthentication(),
          auth.checkAuthentication(),
        ]),
        everyElement(isTrue),
      );
      expect(server.count(me), 1);
      expect(server.count(passwordLogin), 1);
      expect(server.tokens, contains(auth.currentProfile!.token));
    });

    test('a finished check is not reused', () async {
      addProfile('alice');
      server.tokens['alice-token'] = 'alice-id';
      final auth = startApp(current: 'alice');
      expect(await auth.checkAuthentication(), isTrue);
      server.tokens.clear();
      expect(await auth.checkAuthentication(), isFalse);
    });

    test('a 401 during a session leads to a single login', () async {
      addProfile('alice', password: 'pw');
      server.tokens['alice-token'] = 'alice-id';
      final auth = startApp(current: 'alice');
      await auth.checkAuthentication();
      final checks = <Future<bool>>[];
      final sub = api.onUnauthorized
          .listen((_) => checks.add(auth.checkAuthentication()));
      addTearDown(sub.cancel);

      server.tokens.clear();
      await expectLater(
          api.getContinueWatching(), throwsA(isA<DioException>()));
      expect(await auth.checkAuthentication(), isTrue);
      expect(checks, hasLength(1));
      expect(await checks.single, isTrue);
      expect(server.count(passwordLogin), 1);
    });

    test("the check's own 401 does not ask for another check", () async {
      addProfile('alice', password: 'pw');
      var signals = 0;
      final sub = api.onUnauthorized.listen((_) => signals++);
      addTearDown(sub.cancel);
      final auth = startApp(current: 'alice');
      await auth.checkAuthentication();
      await pumpEventQueue();
      expect(signals, 0);
    });
  });

  group('session changes during a check', () {
    for (final password in [null, 'pw']) {
      test(
          'a late answer for the old profile '
          '${password == null ? 'without' : 'with'} password is dropped',
          () async {
        addProfile('alice', password: password);
        addProfile('bob');
        server.tokens['bob-token'] = 'bob-id';
        final (arrived, release) = server.hold(me);
        final auth = startApp(current: 'alice');
        final aliceCheck = auth.checkAuthentication();
        await arrived;

        pickProfile(auth, 'bob');
        // Bob does not have to wait for Alice's answer.
        expect(await auth.checkAuthentication(), isTrue);
        release();

        expect(await aliceCheck, isTrue, reason: 'reports the new session');
        expect(auth.currentProfile!.id, 'bob-id');
        expect(auth.currentProfileid(), profileId('bob'));
        expect(api.headers['Authorization'], contains('Token="bob-token"'));
        expect(server.count(passwordLogin), 0);
      });
    }

    test('a late login of the old profile is dropped', () async {
      addProfile('alice', password: 'pw');
      addProfile('bob');
      server.tokens['bob-token'] = 'bob-id';
      final (arrived, release) = server.hold(passwordLogin);
      final auth = startApp(current: 'alice');
      final aliceCheck = auth.checkAuthentication();
      await arrived;

      pickProfile(auth, 'bob');
      release();

      expect(await aliceCheck, isTrue);
      expect(auth.currentProfile!.id, 'bob-id');
      expect(auth.currentProfileid(), profileId('bob'));
      expect(api.headers['Authorization'], contains('Token="bob-token"'));
    });

    test('a deleted profile does not come back', () async {
      addProfile('alice', password: 'pw');
      final (arrived, release) = server.hold(passwordLogin);
      final auth = startApp(current: 'alice');
      final check = auth.checkAuthentication();
      await arrived;

      await auth.logoutAndDeleteProfile();
      release();

      expect(await check, isFalse);
      expect(auth.currentProfile, isNull);
      expect(db.values, isEmpty);
    });

    test('a login by the user wins over a running check', () async {
      addProfile('alice');
      server.passwords['bob'] = 'pw';
      final (arrived, release) = server.hold(me);
      final auth = startApp(current: 'alice');
      final aliceCheck = auth.checkAuthentication();
      await arrived;

      await auth.login(
          User(name: 'bob', password: 'pw', serverAdress: server.url));
      release();

      expect(await aliceCheck, isTrue);
      expect(auth.currentProfile!.id, 'bob-id');
      expect(auth.currentProfileid(), profileId('bob'));
    });
  });

  test('Quick Connect survives a sign-out while polling', () async {
    final auth = startApp();
    final codeShown = Completer<void>();
    final login = auth.loginByQuickConnect(
        server.url, (_) => codeShown.complete(), CancelToken());
    await codeShown.future;
    await auth.logout();
    server.quickConnectApproved = true;

    expect((await login)!.id, 'quick-id');
    expect(server.count('/QuickConnect/Connect'), 1);
    expect(await auth.checkAuthentication(), isTrue);
    expect(auth.currentProfileid(), profileId('quick'));
  });
}
