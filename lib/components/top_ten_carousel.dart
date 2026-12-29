import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/future_item_carousel.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/screen_paths.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/top_ten_provider.dart';
import 'package:material_ui/material_ui.dart';

/// The most popular items of the library. A separate widget so that updates
/// only rebuild this row and not the whole home screen.
class TopTenCarousel extends ConsumerWidget {
  const TopTenCarousel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.read(apiProvider).currentUser;
    final locale = Localizations.localeOf(context);
    final provider = topTenProvider((
      userId: user?.id,
      server: user?.serverAdress,
      countryCode: (locale.countryCode ?? locale.languageCode).toUpperCase(),
    ));

    final topTen = ref.watch(provider);
    if (topTen.hasError && !topTen.hasValue) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10.0),
      child: FutureItemCarousel(
        onTap: (index, id) {
          context.pushNamed(
            ScreenPaths.home + ScreenPaths.detail,
            queryParameters: {"id": id},
          );
        },
        titleMapping: (e) => e.name!,
        imageMapping: (e) => e.id!,
        blurHashMapping: (e) => e.imageBlurHashes?.primary?.values.first,
        future: ref.watch(provider.future),
        subtitleMapping: (e) => e.productionYear.toString(),
        title: AppLocalizations.of(context)!.top10inYourLibrary,
        overlay: (index, element) => Positioned(
          child: Padding(
            padding: const EdgeInsets.all(5.0),
            child: Container(
              height: 25,
              width: 60,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10.0),
                color: Theme.of(context).buttonTheme.colorScheme!.onPrimary,
              ),
              child: Center(
                child: Text(AppLocalizations.of(context)!.top10(index + 1)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
