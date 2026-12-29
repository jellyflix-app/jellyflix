import 'package:dots_indicator/dots_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/jellyfin_image.dart';
import 'package:jellyflix/components/jfx_text_theme.dart';
import 'package:jellyflix/models/screen_paths.dart';
import 'package:tentacle/tentacle.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';

class ImageBannerInnerLandscape extends HookConsumerWidget {
  final List<BaseItemDto> items;
  final Function(BaseItemDto) onPressedPlay;
  final PageController controller;
  final Function(int) setCurrentPageCallback;
  final int currentPage;
  final bool playButtonPressed;
  final String parentPath;

  const ImageBannerInnerLandscape({
    super.key,
    required this.items,
    required this.onPressedPlay,
    required this.controller,
    required this.setCurrentPageCallback,
    required this.currentPage,
    required this.playButtonPressed,
    required this.parentPath,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Stack(
      alignment: AlignmentDirectional.bottomCenter,
      children: [
        SizedBox(
          height: (MediaQuery.of(context).size.height * 0.45) > 300
              ? (MediaQuery.of(context).size.height * 0.45).roundToDouble()
              : 300,
          child: PageView.builder(
            controller: controller,
            itemCount: items.length,
            onPageChanged: (value) {
              setCurrentPageCallback(value);
            },
            itemBuilder: (context, index) {
              // check if backdrop exists else use primary image
              return Stack(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: (MediaQuery.of(context).size.width * 0.6)
                          .roundToDouble(),
                      child: JellyfinImage(
                        borderRadius: BorderRadius.zero,
                        id: items[index].id!,
                        type: items[index].backdropImageTags!.isNotEmpty
                            ? ImageType.backdrop
                            : ImageType.primary,
                        blurHash: items[index].backdropImageTags!.isNotEmpty
                            ? items[index]
                                  .imageBlurHashes
                                  ?.backdrop
                                  ?.values
                                  .first
                            : items[index]
                                  .imageBlurHashes
                                  ?.primary
                                  ?.values
                                  .first,
                        tag: items[index].backdropImageTags!.isNotEmpty
                            ? items[index].backdropImageTags!.first
                            : items[index].imageTags?["Primary"],
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: (MediaQuery.of(context).size.width * 0.6)
                          .roundToDouble(),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: const Alignment(0.1, 0),
                          end: Alignment.centerLeft,
                          colors: [
                            const Color.fromARGB(30, 0, 0, 0),
                            Theme.of(context).colorScheme.surface,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20.0,
                      vertical: 40,
                    ),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: MediaQuery.of(context).size.width * 0.4,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  items[index].name!,
                                  style: JfxTextTheme.scalingTheme(context)
                                      .headlineSmall,
                                  maxLines: 2,
                                ),
                                Text(
                                  items[index].productionYear.toString(),
                                  style: JfxTextTheme.scalingTheme(context)
                                      .titleMedium,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  items[index].overview ?? "",
                                  style: JfxTextTheme.scalingTheme(context)
                                      .bodyLarge,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 20),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () {
                                  BaseItemDto item = items[index];
                                  onPressedPlay(item);
                                },
                                label: Text(
                                  style: JfxTextTheme.scalingTheme(context)
                                      .bodyLarge!
                                      .copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                  AppLocalizations.of(context)!.play,
                                ),
                                icon: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    0,
                                    0,
                                    10,
                                    0,
                                  ),
                                  child: playButtonPressed
                                      ? const SizedBox(
                                          width: 10,
                                          height: 10,
                                          child: CircularProgressIndicator(),
                                        )
                                      : const SizedBox(
                                          width: 10,
                                          child: Icon(Icons.play_arrow_rounded),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              TextButton(
                                onPressed: () {
                                  context.pushNamed(
                                    parentPath + ScreenPaths.detail,
                                    queryParameters: {"id": items[index].id!},
                                  );
                                },
                                child: Text(
                                  style: JfxTextTheme.scalingTheme(context)
                                      .bodyLarge!
                                      .copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                  AppLocalizations.of(context)!.moreInfo,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(10.0),
          child: DotsIndicator(
            dotsCount: items.length,
            position: currentPage.toDouble(),
            decorator: DotsDecorator(
              activeColor: Theme.of(context).buttonTheme.colorScheme!.primary,
              activeShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5.0),
              ),
              activeSize: const Size(40.0, 10.0),
              size: const Size(20, 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5.0),
              ),
            ),
            onTap: (position) {
              controller.animateToPage(
                position,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeIn,
              );
            },
          ),
        ),
      ],
    );
  }
}
