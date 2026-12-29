import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/episode_to_play.dart';
import 'package:tentacle/tentacle.dart';

BaseItemDto _episode(String id, {bool played = false, int position = 0}) =>
    standardSerializers.deserializeWith(BaseItemDto.serializer, {
      'Id': id,
      'UserData': {
        'Key': id,
        'ItemId': id,
        'Played': played,
        'PlaybackPositionTicks': position,
      },
    })!;

class _FakeApi implements ApiService {
  _FakeApi({
    this.details,
    this.inProgress = const [],
    this.nextUp = const [],
    this.episodes = const [],
  });

  final BaseItemDto? details;
  final List<BaseItemDto> inProgress, nextUp, episodes;

  @override
  Future<BaseItemDto> getItemDetails(String id) async => details!;

  @override
  Future<List<BaseItemDto>> getContinueWatching({String? parentId}) async =>
      inProgress;

  @override
  Future<List<BaseItemDto>> getNextUpEpisode({String? seriesId}) async =>
      nextUp;

  @override
  Future<List<BaseItemDto>> getEpisodes(String id) async => episodes;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('the focused episode wins over another one in progress', () async {
    final api = _FakeApi(
      details: _episode('focused', position: 42),
      inProgress: [_episode('other', position: 7)],
    );
    final result = await episodeToPlay(api, 's', focusedEpisodeId: 'focused');
    expect(result!.id, 'focused');
    expect(result.userData!.playbackPositionTicks, 42);
  });

  test('moves on once the focused episode has been watched', () async {
    final api = _FakeApi(
      details: _episode('focused', played: true),
      nextUp: [_episode('next')],
    );
    final result = await episodeToPlay(api, 's', focusedEpisodeId: 'focused');
    expect(result!.id, 'next');
  });

  test('without a focused episode: in progress, next up, first', () async {
    final a = [_episode('a')], b = [_episode('b')], c = [_episode('c')];
    Future<String?> play(_FakeApi api) async =>
        (await episodeToPlay(api, 's'))?.id;
    expect(await play(_FakeApi(inProgress: a, nextUp: b, episodes: c)), 'a');
    expect(await play(_FakeApi(nextUp: b, episodes: c)), 'b');
    expect(await play(_FakeApi(episodes: c)), 'c');
    expect(await play(_FakeApi()), isNull);
  });
}
