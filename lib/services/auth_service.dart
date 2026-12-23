import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/database_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';

class AuthService {
  final ApiService _apiService;

  final DatabaseService _databaseService;

  final StreamController<bool> _authStateStream = StreamController();

  final JfxLogger _logger;

  Stream<bool> get authStateChange => _authStateStream.stream;

  Future<bool> get isAuthenticated => _authStateStream.stream.last;

  User? get currentProfile => _apiService.currentUser;

  AuthService(
      {required ApiService apiService,
      required DatabaseService databaseService,
      required JfxLogger logger})
      : _apiService = apiService,
        _databaseService = databaseService,
        _logger = logger {
    _authStateStream.add(false);
    checkAuthentication().then((value) {
      _authStateStream.add(value);
    });
  }

  /// Changes whenever the user signs in, signs out or picks another profile.
  /// A check that started in an older session must not change anything.
  int _session = 0;
  Future<bool>? _runningCheck;

  void _startNewSession() {
    _session++;
    _runningCheck = null;
  }

  /// Passed to sign-ins the user started: they always win over running checks.
  bool _replaceSession() {
    _startNewSession();
    return true;
  }

  /// Checks the token of the current profile. Only one check runs per session:
  /// concurrent callers share it, and callers of a check that was overtaken by
  /// a session change get the result for the new session.
  Future<bool> checkAuthentication() {
    final running = _runningCheck;
    if (running != null) return running;

    late final Future<bool> check;
    check = _checkSession(_session).then<bool>((authenticated) {
      if (authenticated == null) return checkAuthentication();
      _authStateStream.add(authenticated);
      return authenticated;
    }).whenComplete(() {
      if (identical(_runningCheck, check)) _runningCheck = null;
    });
    return _runningCheck = check;
  }

  /// Returns null if the session changed while the check was running.
  Future<bool?> _checkSession(int session) async {
    bool isCurrent() => session == _session;

    var result = await _apiService.checkAuthentication();
    if (!isCurrent()) return null;
    if (result == AuthCheck.valid) {
      _logger.verbose("Auth: Reused credentials. User is authenticated");
      return true;
    }
    String? profileId = currentProfileid();
    if (profileId == null) {
      _logger.verbose("Auth: No profile found. Cannot check authentication");
      return false;
    }
    User? user = _databaseService.get(profileId);
    if (user == null) {
      _logger.verbose("Auth: Unkown error. User is not authenticated");
      return false;
    }

    if (result == AuthCheck.signedOut) {
      try {
        await _apiService.registerAccessToken(user, canCommit: isCurrent);
      } catch (e) {
        if (!isCurrent()) return null;
        _logger.error("Auth: Could not restore the saved session: $e");
        return false;
      }
      result = await _apiService.checkAuthentication();
      if (!isCurrent()) return null;
    }
    if (result == AuthCheck.valid) {
      _logger.verbose("Auth: User is authenticated");
      return true;
    }
    if (result == AuthCheck.unreachable) {
      _logger.verbose("Auth: Could not verify token (network), keeping session");
      return true;
    }

    _logger.verbose("Auth: token rejected");
    if (user.password != null) {
      _logger.verbose("Auth: signing in again with the saved password");
      try {
        await _login(user, canCommit: isCurrent);
        return isCurrent() ? true : null;
      } catch (e) {
        if (!isCurrent()) return null;
        // Only the server refusing the password ends the session. Anything
        // else (timeout, no connection, 5xx) is retried by the next check.
        final status = e is DioException ? e.response?.statusCode : null;
        if (status != 401 && status != 403) {
          _logger.error("Auth: Could not sign in again, keeping session: $e");
          return true;
        }
        _logger.error("Auth: Saved password rejected: $e");
      }
    }
    _logger.verbose("Auth: signing out");
    await _apiService.logout();
    return isCurrent() ? false : null;
  }

  Future<User?> loginByQuickConnect(
      String serverAddress, Function(String) code, CancelToken token) async {
    final (url, candidates) = await inferServerUrl(serverAddress);
    if (url == null) {
      String error = 'No valid server found on the given url\n'
          '\nTried the following urls:\n'
          '${candidates.join('\n-------------\n')}';
      _logger.error(error);
      throw Exception(error);
    }

    final user = await _apiService.loginByQuickConnect(
      url,
      code,
      token,
      canCommit: _replaceSession,
    );

    if (user == null) {
      return null;
    }

    _databaseService.put(user.id! + user.serverAdress!, user);
    _databaseService.put("currentProfileId", user.id! + user.serverAdress!);

    _authStateStream.add(true);
    return user;
  }

  Future<User> login(User user) => _login(user, canCommit: _replaceSession);

  Future<User> _login(User user, {required bool Function() canCommit}) async {
    final (url, candidates) = await inferServerUrl(user.serverAdress!);
    if (url == null) {
      String error = 'No valid server found on the given url\n'
          '\nTried the following urls:\n'
          '${candidates.join('\n-------------\n')}';
      _logger.error(error);
      throw Exception(error);
    }

    user = await _apiService.login(
      url,
      user.name!,
      user.password!,
      canCommit: canCommit,
    );

    _databaseService.put(user.id! + user.serverAdress!, user);
    _databaseService.put("currentProfileId", user.id! + user.serverAdress!);

    _authStateStream.add(true);
    return user;
  }

  /// infer the server URL based on the provided incomplete URL.
  Future<(String?, List<String>)> inferServerUrl(String url) async {
    final candidates = generateUrlCandidates(url);
    for (final url in candidates) {
      if (await _isValidJellyfinServer(url)) {
        return (url, <String>[]);
      }
    }
    return (null, candidates);
  }

  Future<bool> _isValidJellyfinServer(String url) async =>
      await _apiService.ping(user: User(serverAdress: url)) ?? false;

  void updateCurrentProfileId(String? profileId) async {
    _startNewSession();
    if (profileId == null) {
      _databaseService.delete("currentProfileId");
    }
    _databaseService.put("currentProfileId", profileId);
  }

  Future<void> logout() async {
    _startNewSession();
    await _apiService.logout();
    _authStateStream.add(false);
  }

  /// [profileId] is a combination of userid and server url
  Future<void> logoutAndDeleteProfile({String? profileId}) async {
    await logout();
    profileId ??= currentProfileid();
    _databaseService.delete(profileId!);
    _databaseService.delete("currentProfileId");
    // A check started since logout() may still hold the deleted profile.
    _startNewSession();
  }

  Future switchProfile(String profileId) async {
    _startNewSession();
    User? user = _databaseService.get(profileId);
    if (user != null && user.serverAdress != null && user.token != null) {
      if (user.password != null) {
        await _apiService.login(user.serverAdress!, user.name!, user.password!);
      } else {
        await _apiService.registerAccessToken(user);
      }

      _authStateStream.add(true);
    } else {
      String error = "Profile not found. Cannot switch profile";
      _logger.error(error);
      throw Exception(error);
    }
  }

  User? savedProfile() {
    final id = currentProfileid();
    return id == null ? null : _databaseService.get(id);
  }

  String? currentProfileid() {
    String? currentProfileIndexString =
        _databaseService.get("currentProfileId");
    return currentProfileIndexString;
  }

  Future<List<User>> getAllProfiles() async {
    Map allValues = await _databaseService.getAll();
    allValues.remove("currentProfileId");
    List<User> profiles = allValues.values.map((e) => e as User).toList();

    return profiles;
  }

  Future<bool?> checkServerReachable({String? profileId}) async {
    // get latest element from the stream
    profileId ??= currentProfileid();
    if (profileId == null) {
      _logger
          .verbose("Auth: No profile found. Cannot check server reachability");
      return null;
    }
    User? user = _databaseService.get(profileId);

    bool? isReachable = await _apiService.ping(user: user);
    _logger.verbose("Auth: Server is reachable: $isReachable");
    return isReachable;
  }
}

/// Function to generate URL candidates based on the input URL.
List<String> generateUrlCandidates(String input) {
  if (input.endsWith('/')) {
    input = input.substring(0, input.length - 1);
  }

  final result = parseUrl(input);
  if (result == null) return [];

  final (scheme, host, port, path) = result;

  List<String> protoCandidates = [];
  List<String> supportedProtos = ['https:', 'http:'];

  if (scheme.isNotEmpty) {
    protoCandidates.add('$scheme//$host');
  } else {
    // The user did not declare a protocol
    for (String proto in supportedProtos) {
      protoCandidates.add('$proto//$host');
    }
  }

  List<String> finalCandidates = [];
  if (port.isNotEmpty) {
    for (String candidate in protoCandidates) {
      finalCandidates.add('$candidate:$port$path');
    }
  } else {
    // The port wasn't declared, so use default Jellyfin and protocol ports
    for (final finalUrl in protoCandidates) {
      // add url without port
      finalCandidates.add('$finalUrl$path');
      // Jellyfin defaults
      if (finalUrl.startsWith('https')) {
        finalCandidates.add('$finalUrl:8920$path');
      } else if (finalUrl.startsWith('http')) {
        finalCandidates.add('$finalUrl:8096$path');
      }
    }
  }

  return finalCandidates;
}

/// parse url and separate it into its components
/// if you are wondering why we don't use Uri.tryParse() it cannot parse ipv4 or ipv6 addresses
(String, String, String, String)? parseUrl(String input) {
  if (!(input.startsWith('http://') || input.startsWith('https://'))) {
    // fill in a empty protocol, so regex matches
    input = 'none://$input';
  }

  final rgx = RegExp(r'^(.*:)//([A-Za-z0-9\-.]+)(:[0-9]+)?(.*)$');
  final match = rgx.firstMatch(input);

  if (match != null) {
    var scheme = match.group(1) ?? '';
    final body = match.group(2) ?? '';
    final port = match.group(3)?.substring(1) ?? ''; // Remove leading colon
    final path = match.group(4) ?? '';

    if (scheme == 'none:') {
      scheme = '';
    }
    return (scheme, body, port, path);
  }
  return null;
}
