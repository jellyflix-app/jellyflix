import 'dart:async';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/episode_list_tile.dart';
import 'package:jellyflix/components/jfx_text_theme.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/input_mode_provider.dart';
import 'package:tentacle/tentacle.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Splits [episodes] into seasons, keeping the order the server sent.
///
/// A series merged from several folders has one physical season per folder, so
/// episodes of the same season can have different season ids. The season number
/// is what the server merges by. The id only separates unnumbered seasons.
List<List<BaseItemDto>> groupEpisodesBySeason(Iterable<BaseItemDto> episodes) {
  final seasons = <Object?, List<BaseItemDto>>{};
  for (final episode in episodes) {
    seasons
        .putIfAbsent(episode.parentIndexNumber ?? episode.seasonId, () => [])
        .add(episode);
  }
  return seasons.values.toList();
}

class EpisodeList extends HookConsumerWidget {
  const EpisodeList({
    super.key,
    required this.data,
    required this.markedAsPlayed,
    required this.itemId,
    required this.episodeStreamController,
    required this.parentPath,
    this.focusedEpisodeId,
  });

  final BaseItemDto data;
  final ValueNotifier<bool?> markedAsPlayed;
  final String itemId;
  final StreamController<List<BaseItemDto>> episodeStreamController;
  final String parentPath;

  /// The episode to select the season of and to scroll to once it is loaded.
  final String? focusedEpisodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // null until the user picks a season
    final seasonSelection = useState<int?>(null);
    final focusedEpisodeKey = useMemoized(GlobalKey.new);
    final focusedSeasonKey = useMemoized(GlobalKey.new);
    final focusNode = useFocusNode();
    final hasScrolled = useRef(false);

    void scrollToFocusedEpisode() {
      final episodeContext = focusedEpisodeKey.currentContext;
      if (episodeContext == null || !episodeContext.mounted) return;
      const duration = Duration(milliseconds: 400);
      Scrollable.ensureVisible(episodeContext,
          alignment: 0.5, duration: duration, curve: Curves.easeInOut);
      // Only the row of seasons, ensureVisible would also move the page.
      final seasonContext = focusedSeasonKey.currentContext;
      if (seasonContext != null) {
        Scrollable.of(seasonContext).position.ensureVisible(
            seasonContext.findRenderObject()!,
            alignment: 0.5,
            duration: duration,
            curve: Curves.easeInOut);
      }
      if (ref.read(shouldShowFocusIndicatorProvider)) {
        focusNode.requestFocus();
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0, horizontal: 10.0),
          child: Text(AppLocalizations.of(context)!.episodes,
              style: JfxTextTheme.scalingTheme(context).headlineSmall),
        ),
        StreamBuilder(
          stream: episodeStreamController.stream,
          builder: (context, snapshot) {
            final seasons = groupEpisodesBySeason(snapshot.data ?? const []);
            final focusedSeason = seasons.indexWhere(
                (season) => season.any((e) => e.id == focusedEpisodeId));
            final selectedSeason =
                seasonSelection.value ?? max(focusedSeason, 0);
            final episodes = seasons.isEmpty
                ? const <BaseItemDto>[]
                : seasons[selectedSeason];
            if (!hasScrolled.value &&
                episodes.any((e) => e.id == focusedEpisodeId)) {
              hasScrolled.value = true;
              WidgetsBinding.instance
                  .addPostFrameCallback((_) => scrollToFocusedEpisode());
            }
            return Skeletonizer(
              enabled: !snapshot.hasData,
              child: Column(
                children: [
                  SizedBox(
                    width: MediaQuery.of(context).size.width,
                    height: 60,
                    // Not lazy, so that it can scroll to any season.
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: List.generate(seasons.length, (index) {
                          return Padding(
                            key: index == focusedSeason
                                ? focusedSeasonKey
                                : null,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10.0),
                            child: ChoiceChip(
                                selected: selectedSeason == index,
                                onSelected: (selected) {
                                  seasonSelection.value = index;
                                },
                                label: Text(
                                  seasons[index].first.seasonName ?? '',
                                  style: JfxTextTheme.scalingTheme(context)
                                      .bodyLarge!
                                      .copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                )),
                          );
                        }),
                      ),
                    ),
                  ),
                  ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: episodes.length,
                    itemBuilder: (context, index) {
                      BaseItemDto item = episodes[index];
                      final isFocused = item.id == focusedEpisodeId;
                      return EpisodeListTile(
                        key: isFocused ? focusedEpisodeKey : null,
                        focusNode: isFocused ? focusNode : null,
                        parentPath: parentPath,
                        episode: item,
                        onSelected: (value) async {
                          if (value == 'mark_as_played') {
                            await ref.read(apiProvider).markAsPlayed(
                                itemId: item.id!,
                                played: !item.userData!.played!);
                            if (markedAsPlayed.value == true &&
                                item.userData!.played!) {
                              markedAsPlayed.value = false;
                            } else if (markedAsPlayed.value == false &&
                                episodes
                                        .where((element) =>
                                            element.userData!.played == false)
                                        .length ==
                                    1 &&
                                !item.userData!.played!) {
                              markedAsPlayed.value = true;
                            }

                            episodeStreamController.add(await ref
                                .read(apiProvider)
                                .getEpisodes(itemId));
                          }
                        },
                      );
                    },
                  )
                ],
              ),
            );
            // } else {
            //   return const CircularProgressIndicator();
            // }
          },
        ),
      ],
    );
  }
}
