import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/database_provider.dart';
import 'package:tentacle/tentacle.dart';
import 'package:transparent_image/transparent_image.dart';

/// Shows a Jellyfin item image, requested in the size it is displayed at.
///
/// The widget measures its own constraints, converts them to physical pixels
/// and rounds them up to one of [_sizeSteps]. Rounding to fixed steps keeps
/// the URLs (and so the client and server caches) stable across small layout
/// changes, while the server only sends as many pixels as needed.
class JellyfinImage extends HookConsumerWidget {
  final String id;
  final ImageType type;
  final String? blurHash;
  final String? tag;
  final BorderRadius? borderRadius;

  const JellyfinImage({
    super.key,
    required this.id,
    required this.type,
    this.blurHash,
    this.tag,
    this.borderRadius,
  });

  /// Physical pixel sizes images are requested in.
  static const List<int> _sizeSteps = [
    100, 150, 200, 300, 400, 500, 600, 800, 1000, 1200, 1600, 2000, 2400, //
    3000, 3840,
  ];

  static int _roundUpToStep(double pixels) {
    for (final step in _sizeSteps) {
      if (step >= pixels) return step;
    }
    return _sizeSteps.last;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final pixelRatio = MediaQuery.devicePixelRatioOf(context);
        final screenSize = MediaQuery.sizeOf(context);

        final double? logicalWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : (constraints.hasBoundedHeight ? null : screenSize.width);
        final double? logicalHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : (constraints.hasBoundedWidth ? null : screenSize.height);

        final int? width = logicalWidth == null
            ? null
            : _roundUpToStep(logicalWidth * pixelRatio);
        final int? height = logicalHeight == null
            ? null
            : _roundUpToStep(logicalHeight * pixelRatio);

        final api = ref.read(apiProvider);
        // fillWidth/fillHeight only take effect when both are given.
        final bool fill = width != null && height != null;
        final String url = api.getImageUrl(
          id,
          type,
          fillWidth: fill ? width : null,
          fillHeight: fill ? height : null,
          maxWidth: fill ? null : width,
          maxHeight: fill ? null : height,
          tag: tag,
        );

        // Safety net in case the server ignores the size parameters: never
        // decode more than needed. Only the width is set so the aspect ratio is
        // kept; it allows sources up to 3:1 to still cover the box. Images are
        // never upscaled, so this has no cost when the server already resized.
        final int? decodeWidth = (width == null && height == null)
            ? null
            : max(width ?? 0, (height ?? 0) * 3);

        bool disableImageCaching =
            ref.read(databaseProvider("settings")).get("disableImageCaching") ??
            false;
        if (disableImageCaching == true) {
          return ClipRRect(
            borderRadius: borderRadius ?? BorderRadius.circular(10.0),
            // BlurHash has an issue the generates bad state in some cases
            // https://github.com/fluttercommunity/flutter_blurhash/issues/40
            child: BlurHash(
              hash: blurHash ?? "L5H2EC=PM+yV0g-mq.wG9GofR*of",
              imageFit: BoxFit.cover,
              httpHeaders: api.headers,
              image: url,
              errorBuilder: (context, error, stackTrace) {
                return Image.memory(kTransparentImage, fit: BoxFit.cover);
              },
            ),
          );
        }

        return CachedNetworkImage(
          width: double.infinity,
          imageUrl: url,
          httpHeaders: api.headers,
          fit: BoxFit.cover,
          memCacheWidth: decodeWidth,
          imageBuilder: (context, imageProvider) => Container(
            decoration: BoxDecoration(
              borderRadius: borderRadius ?? BorderRadius.circular(10.0),
              image: DecorationImage(
                // CachedNetworkImage passes the provider without memCacheWidth.
                // Without the same resize here, the image would be decoded a
                // second time in full size.
                image: ResizeImage.resizeIfNeeded(
                  decodeWidth,
                  null,
                  imageProvider,
                ),
                fit: BoxFit.cover,
              ),
            ),
          ),
          placeholder: blurHash == null
              ? null
              : (context, url) {
                  return ClipRRect(
                    borderRadius: borderRadius ?? BorderRadius.circular(10.0),
                    child: BlurHash(hash: blurHash!, imageFit: BoxFit.cover),
                  );
                },
          errorWidget: (context, url, error) {
            return const SizedBox();
          },
          errorListener: (value) {
            //! Errors can't be caught right now
            //! There is a pr to fix this: https://github.com/Baseflow/flutter_cached_network_image/pull/777
          },
        );
      },
    );
  }
}
