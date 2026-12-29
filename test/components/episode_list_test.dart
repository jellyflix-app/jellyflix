import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/episode_list.dart';
import 'package:jellyflix/components/episode_list_tile.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/database_provider.dart';
import 'package:jellyflix/providers/download_provider.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/download_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tentacle/tentacle.dart';

import '../support/memory_database.dart';

Map<String, dynamic> _episode(
  String id, {
  required String seasonId,
  int? season,
  String? seasonName,
  int? number,
  bool played = false,
}) => {
  'Id': id,
  'Name': 'Episode $id',
  'Type': 'Episode',
  'IndexNumber': number,
  'ParentIndexNumber': season,
  'SeasonId': seasonId,
  'SeasonName': seasonName ?? 'Season $season',
  'UserData': {'Key': id, 'ItemId': id, 'Played': played},
};

List<BaseItemDto> _decode(List<Map<String, dynamic>> items) =>
    standardSerializers
        .deserializeWith(BaseItemDtoQueryResult.serializer, {'Items': items})!
        .items!
        .toList();

/// What /Shows/{id}/Episodes returns for a series merged from three folders:
/// every episode is there, but with the season id of its own folder.
List<Map<String, dynamic>> _mergedSeries({Set<String> played = const {}}) => [
  for (final (id, seasonId, season, number) in [
    ('a', 'folder1-s1', 1, 1),
    ('b', 'folder2-s1', 1, 2),
    ('c', 'folder3-s1', 1, 3),
    ('d', 'folder1-s2', 2, 1),
    ('e', 'folder3-s2', 2, 2),
  ])
    _episode(
      id,
      seasonId: seasonId,
      season: season,
      number: number,
      played: played.contains(id),
    ),
];

class _FakeApi implements ApiService {
  final played = <String>{};

  @override
  Map<String, String> headers = {};

  @override
  String getImageUrl(
    String id,
    ImageType type, {
    int? fillWidth,
    int? fillHeight,
    int? maxWidth,
    int? maxHeight,
    int? quality,
    String? tag,
  }) => 'http://127.0.0.1/$id';

  @override
  Future<List<BaseItemDto>> getEpisodes(String id) async =>
      _decode(_mergedSeries(played: played));

  @override
  Future<void> markAsPlayed({
    required String itemId,
    required bool played,
  }) async {
    played ? this.played.add(itemId) : this.played.remove(itemId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDownload implements DownloadService {
  @override
  bool isDownloading = false;

  @override
  Future<int?> calculateProgress() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  List<List<String>> ids(List<Map<String, dynamic>> items) =>
      groupEpisodesBySeason(
        _decode(items),
      ).map((season) => season.map((e) => e.id!).toList()).toList();

  group('groupEpisodesBySeason', () {
    test('merges the season folders of a merged series', () {
      expect(ids(_mergedSeries()), [
        ['a', 'b', 'c'],
        ['d', 'e'],
      ]);
    });

    test('merges a season that is named differently in each folder', () {
      expect(
        ids([
          _episode('a', seasonId: 'x', season: 1, seasonName: 'Season 1'),
          _episode('b', seasonId: 'y', season: 1, seasonName: 'Staffel 1'),
        ]),
        [
          ['a', 'b'],
        ],
      );
    });

    test('keeps different seasons with the same name apart', () {
      expect(
        ids([
          _episode('a', seasonId: 'x', season: 1, seasonName: 'Season'),
          _episode('b', seasonId: 'y', season: 2, seasonName: 'Season'),
        ]),
        [
          ['a'],
          ['b'],
        ],
      );
    });

    test('keeps specials and unnumbered seasons', () {
      expect(
        ids([
          _episode('a', seasonId: 'x', season: 0, seasonName: 'Specials'),
          _episode('b', seasonId: 'y', seasonName: 'Season Unknown'),
          _episode('c', seasonId: 'y', seasonName: 'Season Unknown'),
          _episode('d', seasonId: 'z', seasonName: 'Extras'),
        ]),
        [
          ['a'],
          ['b', 'c'],
          ['d'],
        ],
      );
    });

    test('accepts a series without episodes', () {
      expect(ids([]), isEmpty);
    });
  });

  group('EpisodeList', () {
    late _FakeApi api;
    late StreamController<List<BaseItemDto>> stream;
    late ValueNotifier<bool?> markedAsPlayed;

    Future<void> pumpList(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(tester.view.reset);
      api = _FakeApi();
      stream = StreamController();
      addTearDown(stream.close);
      markedAsPlayed = ValueNotifier(false);
      addTearDown(markedAsPlayed.dispose);
      final settings = MemoryDatabase()..values['disableImageCaching'] = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(api),
            databaseProvider.overrideWith((ref, name) => settings),
            downloadProvider.overrideWith((ref, id) => _FakeDownload()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: EpisodeList(
                  data: BaseItemDto((b) => b..id = 'series'),
                  markedAsPlayed: markedAsPlayed,
                  itemId: 'series',
                  episodeStreamController: stream,
                  parentPath: '',
                ),
              ),
            ),
          ),
        ),
      );
    }

    List<String> shown(WidgetTester tester) => tester
        .widgetList<EpisodeListTile>(find.byType(EpisodeListTile))
        .map((tile) => tile.episode.id!)
        .toList();

    testWidgets('shows all episodes of a merged series', (tester) async {
      await pumpList(tester);
      stream.add(await api.getEpisodes('series'));
      await tester.pump();
      await tester.pump();

      expect(find.byType(ChoiceChip), findsNWidgets(2));
      expect(shown(tester), ['a', 'b', 'c']);

      await tester.tap(find.text('Season 2'));
      await tester.pump();
      expect(shown(tester), ['d', 'e']);
    });

    testWidgets('marks an episode from another folder as played', (
      tester,
    ) async {
      await pumpList(tester);
      stream.add(await api.getEpisodes('series'));
      await tester.pump();
      await tester.pump();

      final tile = tester.widget<EpisodeListTile>(
        find.byType(EpisodeListTile).at(1),
      );
      await tile.onSelected('mark_as_played');
      await tester.pump();
      await tester.pump();

      expect(api.played, {'b'});
      expect(shown(tester), ['a', 'b', 'c']);
      final updated = tester.widget<EpisodeListTile>(
        find.byType(EpisodeListTile).at(1),
      );
      expect(updated.episode.userData!.played, isTrue);
      expect(markedAsPlayed.value, isFalse);
    });

    testWidgets('shows a series without episodes', (tester) async {
      await pumpList(tester);
      stream.add([]);
      await tester.pump();
      await tester.pump();

      expect(find.byType(ChoiceChip), findsNothing);
      expect(shown(tester), isEmpty);
    });
  });
}
