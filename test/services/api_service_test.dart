import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/device_info_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tentacle/tentacle.dart' hide PackageInfo;

import '../support/fake_device_info_service.dart';

class _NetworkTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _QuietLogger extends JfxLogger {
  @override
  void info(String message) {}
}

class _Request {
  _Request(this.method, this.uri, this.authorization, this.body);
  final String method;
  final Uri uri;
  final String? authorization;
  final dynamic body;
}

void main() {
  _NetworkTestBinding();
  late HttpServer server;
  late ApiService api;
  late String baseUrl;
  final requests = <_Request>[];
  late Object? Function(_Request) respond;
  var statusCode = HttpStatus.ok;

  final authentication = <String, dynamic>{
    'User': {'Id': 'user-id', 'Name': 'Alice'},
    'AccessToken': 'test-token',
    'ServerId': 'server-id',
  };
  final playback = <String, dynamic>{
    'PlaySessionId': 'session-id',
    'MediaSources': [
      {
        'Id': 'source-id',
        'Container': 'mkv',
        'SupportsDirectStream': true,
        'SupportsTranscoding': true,
        'DefaultAudioStreamIndex': 1,
        'DefaultSubtitleStreamIndex': -1,
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'h264'},
          {'Index': 1, 'Type': 'Audio', 'Codec': 'aac'},
        ],
      },
    ],
  };

  setUp(() async {
    requests.clear();
    statusCode = HttpStatus.ok;
    respond = (_) => <String, dynamic>{'Items': []};
    PackageInfo.setMockInitialValues(
      appName: 'Jellyflix',
      packageName: 'com.ambark.jellyflix',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
    );
    // Only an ephemeral loopback fixture is contacted; no real server or account.
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}/jellyfin';
    server.listen((request) async {
      final text = await utf8.decoder.bind(request).join();
      final captured = _Request(
        request.method,
        request.uri,
        request.headers.value(HttpHeaders.authorizationHeader),
        text.isEmpty ? null : jsonDecode(text),
      );
      requests.add(captured);
      final response = respond(captured);
      request.response.statusCode = statusCode;
      request.response.headers.contentType = ContentType.json;
      if (response != null) request.response.write(jsonEncode(response));
      await request.response.close();
    });
    DeviceInfoService.resetCache();
    api = ApiService(
      logger: _QuietLogger(),
      deviceInfoService: FakeDeviceInfoService(),
    );
    await api.registerAccessToken(
      User(
        id: 'user-id',
        name: 'Alice',
        serverAdress: baseUrl,
        token: 'test-token',
      ),
    );
  });

  tearDown(() async {
    await api.logout();
    await server.close(force: true);
  });

  test(
    'password login keeps the base path and decodes the user and token',
    () async {
      respond = (_) => authentication;
      final user = await api.login(baseUrl, 'Alice', 'password');
      expect(user.id, 'user-id');
      expect(user.token, 'test-token');
      expect(requests.single.method, 'POST');
      expect(requests.single.uri.path, '/jellyfin/Users/AuthenticateByName');
      expect(requests.single.body, {'Username': 'Alice', 'Pw': 'password'});
      expect(api.headers['Authorization'], contains('Version="1.2.3"'));
      expect(api.headers['Authorization'], contains('Token="test-token"'));
    },
  );

  test('rejected credentials remain an authentication error', () async {
    statusCode = HttpStatus.unauthorized;
    respond = (_) => {'error': 'Unauthorized'};
    await expectLater(
      api.login(baseUrl, 'Alice', 'wrong-password'),
      throwsA(
        isA<DioException>().having(
          (error) => error.response?.statusCode,
          'status code',
          HttpStatus.unauthorized,
        ),
      ),
    );
  });

  test(
    'Quick Connect uses POST initiation and the authentication API',
    () async {
      respond = (request) {
        switch (request.uri.path) {
          case '/jellyfin/QuickConnect/Initiate':
            return {
              'Code': '123456',
              'Secret': 'secret',
              'Authenticated': false,
            };
          case '/jellyfin/QuickConnect/Connect':
            return {
              'Code': '123456',
              'Secret': 'secret',
              'Authenticated': true,
            };
          default:
            return authentication;
        }
      };
      String? code;
      final user = await api.loginByQuickConnect(
        baseUrl,
        (value) => code = value,
        CancelToken(),
      );
      expect(code, '123456');
      expect(user!.token, 'test-token');
      expect(requests.map((request) => request.method), [
        'POST',
        'GET',
        'POST',
      ]);
      expect(
        requests.last.uri.path,
        '/jellyfin/Users/AuthenticateWithQuickConnect',
      );
      expect(requests.last.body, {'Secret': 'secret'});
    },
  );

  test(
    'library queries preserve authentication and enum query parameters',
    () async {
      respond = (_) => {
        'Items': [
          {'Id': 'item-id', 'Name': 'A movie', 'Type': 'Movie'},
        ],
      };
      final items = await api.getContinueWatching();
      expect(items.single.type, BaseItemKind.movie);
      expect(requests.single.uri.path, '/jellyfin/UserItems/Resume');
      expect(requests.single.uri.queryParameters['mediaTypes'], 'Video');
      expect(requests.single.uri.queryParameters['userId'], 'user-id');
      expect(requests.single.authorization, contains('Token="test-token"'));
      await api.getFilterItems(
        searchTerm: 'movie',
        includeItemTypes: [BaseItemKind.movie],
      );
      expect(requests.last.uri.path, '/jellyfin/Items');
      expect(requests.last.uri.queryParameters['includeItemTypes'], 'Movie');
      expect(requests.last.uri.queryParameters['searchTerm'], 'movie');
    },
  );

  test('top 10 requests only fetch what they need', () async {
    respond = (_) => {
      'Items': [
        {'Id': 'b', 'Type': 'Movie'},
        {'Id': 'a', 'Type': 'Series'},
      ],
    };
    await api.getLibraryProviderIds();
    final library = requests.last.uri.queryParameters;
    expect(library['fields'], 'ProviderIds');
    expect(library['enableImages'], 'false');
    expect(library['enableUserData'], 'false');
    expect(library['recursive'], 'true');

    // The server does not keep the requested order and skips deleted items.
    final items = await api.getItemsByIds(['a', 'deleted', 'b']);
    expect(items.map((e) => e.id), ['a', 'b']);
    expect(requests.last.uri.queryParametersAll['ids'], ['a', 'deleted', 'b']);
  });

  test('Next Up uses the supported Show API parameters', () async {
    respond = (_) => {
      'Items': [
        {'Id': 'episode-id', 'Type': 'Episode'},
      ],
    };
    final items = await api.getNextUpEpisode(seriesId: 'series-id');
    expect(items.single.id, 'episode-id');
    expect(requests.single.uri.path, '/jellyfin/Shows/NextUp');
    expect(requests.single.uri.queryParameters['seriesId'], 'series-id');
    expect(
      requests.single.uri.queryParameters,
      isNot(contains('disableFirstEpisode')),
    );
    await api.getEpisodes('series-id');
    expect(requests.last.uri.path, '/jellyfin/Shows/series-id/Episodes');
  });

  test(
    'creating a watchlist keeps it private and owned by the current user',
    () async {
      respond = (request) => request.uri.path == '/jellyfin/Playlists'
          ? {'Id': 'watchlist-id'}
          : {'Items': []};
      expect(await api.getWatchlistId(), 'watchlist-id');
      final create = requests.last;
      expect(create.method, 'POST');
      expect(create.uri.path, '/jellyfin/Playlists');
      expect(create.body, containsPair('IsPublic', false));
      expect(create.body, containsPair('UserId', 'user-id'));
      expect(create.body, containsPair('Name', 'watchlist'));
    },
  );

  test(
    'changing display preferences preserves other custom preferences',
    () async {
      respond = (_) => {
        'Id': 'usersettings',
        'CustomPrefs': {
          'useEpisodeImagesInNextUpAndResume': 'true',
          'unrelated': 'keep',
        },
      };
      expect(await api.getUseEpisodeImagesInNextUpAndResume(), isTrue);
      await api.setUseEpisodeImagesInNextUpAndResume(false);
      final update = requests.last;
      expect(update.method, 'POST');
      expect(update.uri.path, '/jellyfin/DisplayPreferences/usersettings');
      expect(update.uri.queryParameters['client'], 'emby');
      expect(update.body['CustomPrefs'], {
        'useEpisodeImagesInNextUpAndResume': 'false',
        'unrelated': 'keep',
      });
    },
  );

  test('downloads request the selected tracks, also when a transcode has to be '
      'forced', () async {
    respond = (request) {
      final forced = request.body['EnableDirectPlay'] == false;
      return {
        'PlaySessionId': 'session-id',
        'MediaSources': [
          {
            'Id': 'source-id',
            'SupportsDirectStream': false,
            'SupportsTranscoding': true,
            if (forced)
              'TranscodingUrl': '/videos/item-id/stream.mkv?AudioStreamIndex=2',
          },
        ],
      };
    };
    final info = await api.getPlaybackInfo(
      itemId: 'item-id',
      audioStreamIndex: 2,
      subtitleStreamIndex: 4,
      maxStreamingBitrate: 8000000,
      forDownload: true,
    );
    expect(info.mediaSources!.single.transcodingUrl, isNotNull);
    expect(requests, hasLength(2));
    for (final request in requests) {
      expect(request.body['AudioStreamIndex'], 2);
      expect(request.body['SubtitleStreamIndex'], 4);
    }
  });

  test('embedded text subtitles are converted with an ffmpeg encoder', () async {
    respond = (_) => playback;
    await api.getPlaybackInfo(itemId: 'item-id', forDownload: true);
    final profiles =
        requests.single.body['DeviceProfile']['SubtitleProfiles'] as List;
    // Jellyfin uses the format of an embed profile as the ffmpeg encoder name.
    // There is no "vtt" encoder, so ffmpeg would fail.
    final embedded = profiles
        .where((profile) => profile['Method'] == 'Embed')
        .map((profile) => profile['Format']);
    expect(embedded.first, 'webvtt');
    expect(embedded, isNot(contains('vtt')));
    // The external format is the file extension of the subtitle URL.
    final external = profiles
        .where((profile) => profile['Method'] == 'External')
        .map((profile) => profile['Format']);
    expect(external, contains('vtt'));
  });

  test(
    'playback profiles and progress reports retain their JSON contracts',
    () async {
      respond = (_) => playback;
      final response = await api.postPlaybackInfoRequest(
        'item-id',
        10000000,
        1,
        -1,
        20000000,
        false,
      );
      final request = requests.single;
      expect(request.uri.path, '/jellyfin/Items/item-id/PlaybackInfo');
      expect(request.body, containsPair('UserId', 'user-id'));
      expect(request.body, containsPair('EnableDirectPlay', true));
      expect(
        request.body['DeviceProfile']['DirectPlayProfiles'].single['Type'],
        'Video',
      );
      expect(
        api.getStreamUrl(response.data!),
        startsWith('$baseUrl/Videos/source-id/stream.mkv'),
      );
      respond = (_) => null;
      await api.reportStartPlayback(20000000);
      await api.reportPlaybackProgress(25000000, isPaused: true);
      await api.reportStopPlayback(30000000);
      expect(requests.skip(1).map((request) => request.uri.path), [
        '/jellyfin/Sessions/Playing',
        '/jellyfin/Sessions/Playing/Progress',
        '/jellyfin/Sessions/Playing/Stopped',
      ]);
      expect(requests[1].body, containsPair('IsPaused', false));
      expect(requests[2].body, containsPair('IsPaused', true));
      expect(requests.last.body, containsPair('PlaySessionId', 'session-id'));
      expect(requests.last.body, containsPair('PositionTicks', 30000000));
    },
  );
}
