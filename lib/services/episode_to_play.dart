import 'package:jellyflix/services/api_service.dart';
import 'package:tentacle/tentacle.dart';

/// The episode the play button of a series starts.
///
/// [focusedEpisodeId] is the episode the series was opened for. It wins until
/// it has been watched. After that, or without it, the server decides: an
/// episode in progress, then the next one up, then the first one.
Future<BaseItemDto?> episodeToPlay(ApiService api, String seriesId,
    {String? focusedEpisodeId}) async {
  if (focusedEpisodeId != null) {
    // Loaded again on purpose: the position changes when returning from the
    // player.
    final episode = await api.getItemDetails(focusedEpisodeId);
    final watched = (episode.userData?.played ?? false) &&
        (episode.userData?.playbackPositionTicks ?? 0) == 0;
    if (!watched) return episode;
  }
  final inProgress = await api.getContinueWatching(parentId: seriesId);
  if (inProgress.isNotEmpty) return inProgress.first;
  final nextUp = await api.getNextUpEpisode(seriesId: seriesId);
  if (nextUp.isNotEmpty) return nextUp.first;
  final episodes = await api.getEpisodes(seriesId);
  return episodes.isEmpty ? null : episodes.first;
}
