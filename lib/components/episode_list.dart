import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/episode_list_tile.dart';
import 'package:jellyflix/components/jfx_text_theme.dart';
import 'package:jellyflix/providers/api_provider.dart';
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
  });

  final BaseItemDto data;
  final ValueNotifier<bool?> markedAsPlayed;
  final String itemId;
  final StreamController<List<BaseItemDto>> episodeStreamController;
  final String parentPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seasonSelection = useState(0);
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
            final episodes = seasons.isEmpty
                ? const <BaseItemDto>[]
                : seasons[seasonSelection.value];
            return Skeletonizer(
              enabled: !snapshot.hasData,
              child: Column(
                children: [
                  SizedBox(
                    width: MediaQuery.of(context).size.width,
                    height: 60,
                    child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        shrinkWrap: true,
                        itemCount: seasons.length,
                        itemBuilder: (context, index) {
                          return Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10.0),
                            child: ChoiceChip(
                                selected: seasonSelection.value == index,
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
                  ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: episodes.length,
                    itemBuilder: (context, index) {
                      BaseItemDto item = episodes[index];
                      return EpisodeListTile(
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
