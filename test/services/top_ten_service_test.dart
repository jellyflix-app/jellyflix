import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/database_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:jellyflix/services/top_ten_service.dart';
import 'package:tentacle/tentacle.dart';

class _FakeDatabase extends Fake implements DatabaseService {
  final values = <String, dynamic>{};
  @override
  dynamic get(String key) => values[key];
  @override
  Future<void> put(String key, dynamic value) async => values[key] = value;
}

class _QuietLogger extends JfxLogger {
  @override
  void warning(String message) {}
}

BaseItemDto _item(String id, BaseItemKind type, String? tmdb) => BaseItemDto(
  (b) => b
    ..id = id
    ..type = type
    ..providerIds.addAll({if (tmdb != null) 'Tmdb': tmdb}),
);

class _FakeApi extends Fake implements ApiService {
  @override
  User? currentUser = User(id: 'user', serverAdress: 'http://server');
  final rankings = <String, List<Map<String, num>>>{
    'US-popular-movie': [
      {'i': 1, 'p': 10},
      {'i': 2, 'p': 30},
    ],
    'US-popular-tv': [
      {'i': 1, 'p': 20},
    ],
  };
  List<BaseItemDto> library = [
    _item('movie-1', BaseItemKind.movie, '1'),
    _item('movie-2', BaseItemKind.movie, '2'),
    _item('movie-2-copy', BaseItemKind.movie, '2'),
    _item('show-1', BaseItemKind.series, '1'),
    _item('no-tmdb', BaseItemKind.movie, null),
    _item('bad-tmdb', BaseItemKind.movie, 'x'),
  ];
  final timeouts = <String>{};
  int libraryLoads = 0;
  void Function()? onLibraryLoad;
  void Function()? onItemsLoad;

  @override
  Future<String> getPopularityRanking(String name) async {
    final options = RequestOptions(path: name);
    if (timeouts.contains(name)) {
      throw DioException.connectionTimeout(
        timeout: const Duration(seconds: 10),
        requestOptions: options,
      );
    }
    final ranking = rankings[name];
    if (ranking == null) {
      throw DioException.badResponse(
        statusCode: 404,
        requestOptions: options,
        response: Response(requestOptions: options, statusCode: 404),
      );
    }
    return jsonEncode(ranking);
  }

  @override
  Future<List<BaseItemDto>> getLibraryProviderIds() async {
    libraryLoads++;
    onLibraryLoad?.call();
    return library;
  }

  @override
  Future<List<BaseItemDto>> getItemsByIds(List<String> ids) async {
    onItemsLoad?.call();
    return [for (final id in ids) ...library.where((e) => e.id == id)];
  }
}

void main() {
  late _FakeApi api;
  late _FakeDatabase database;
  late DateTime now;

  setUp(() {
    api = _FakeApi();
    database = _FakeDatabase();
    now = DateTime(2026, 1, 1);
  });

  Future<List<List<String?>>> load([String country = 'DE']) => TopTenService(
    api: api,
    database: database,
    logger: _QuietLogger(),
    now: () => now,
  ).watch(country).map((e) => e.map((i) => i.id).toList()).toList();

  const ranked = ['movie-2', 'show-1', 'movie-1'];

  test('ranks movies and shows separately, without duplicates', () async {
    // There is no DE list here, so this also covers the US fallback.
    expect(await load(), [ranked]);
  });

  test('limits the result to ten items', () {
    final ids = rankByPopularity((
      movieRanking: jsonEncode([
        for (var i = 0; i < 20; i++) {'i': i, 'p': i},
      ]),
      tvRanking: '[]',
      movies: {for (var i = 0; i < 20; i++) i: '$i'},
      shows: {},
    ));
    expect(ids, [for (var i = 19; i > 9; i--) '$i']);
  });

  test('uses the stored result until it is a day old', () async {
    await load();
    now = now.add(const Duration(hours: 23));
    expect(await load(), [ranked]);
    expect(api.libraryLoads, 1);

    now = now.add(const Duration(hours: 1));
    api.rankings['US-popular-tv'] = [
      {'i': 1, 'p': 99},
    ];
    expect(await load(), [
      ranked,
      ['show-1', 'movie-2', 'movie-1'],
    ]);
    expect(api.libraryLoads, 2);
  });

  test('recomputes for another country', () async {
    await load();
    await load('FR');
    expect(api.libraryLoads, 2);
  });

  test('keeps the stored result when the refresh fails', () async {
    await load();
    now = now.add(const Duration(days: 2));
    api.rankings.clear();
    expect(await load(), [ranked]);
  });

  test('does not replace the country ranking after a timeout', () async {
    api.rankings['DE-popular-movie'] = [
      {'i': 1, 'p': 50},
    ];
    const german = ['movie-1', 'show-1'];
    expect(await load(), [german]);
    final stored = Map.of(database.values);

    now = now.add(const Duration(days: 2));
    api.timeouts.add('DE-popular-movie');
    expect(await load(), [german]);
    expect(database.values, stored);

    // The next load tries again instead of treating the result as fresh.
    api.timeouts.clear();
    await load();
    expect(api.libraryLoads, 3);
    expect(database.values, isNot(stored));
  });

  test('reports an error when there is nothing to show', () async {
    api.rankings.clear();
    await expectLater(load(), throwsA(anything));
    expect(database.values, isEmpty);
  });

  test('does not store an empty result', () async {
    api.library = [];
    expect(await load(), [isEmpty]);
    expect(database.values, isEmpty);
  });

  test('drops the result when the profile is switched meanwhile', () async {
    api.onLibraryLoad = () => api.currentUser = User(id: 'other');
    expect(await load(), isEmpty);
    expect(database.values, isEmpty);
  });

  test('keeps the result when the same user signs in again', () async {
    api.onLibraryLoad = () =>
        api.currentUser = User(id: 'user', serverAdress: 'http://server');
    expect(await load(), [ranked]);
    expect(database.values, hasLength(1));
  });

  test('does not load the library of a profile used in between', () async {
    await load();
    final stored = Map.of(database.values);
    final anna = api.currentUser;
    now = now.add(const Duration(days: 2));
    // Switch to another profile while the stored items load, and back again
    // while the ranking is computed.
    api.onItemsLoad = () =>
        api.currentUser = User(id: 'other', serverAdress: 'http://server');
    api.onLibraryLoad = () => api.currentUser = anna;
    await load();
    expect(api.libraryLoads, 1);
    expect(database.values, stored);
  });
}
