import 'package:flutter/foundation.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// README download section, linked from the web demo dialog.
const String webDemoDownloadUrl =
    'https://github.com/jellyflix-app/jellyflix#download';

typedef WebDemoLaunchUrl = Future<bool> Function(Uri uri);

Future<bool> _launchDownloadUrl(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Shows the web demo dialog when [isWeb] and returns whether it did.
///
/// Call this before reading a player helper provider: constructing a
/// helper creates a media_kit [Player] and requests playback info.
/// Returns `true` on web (dialog shown, caller must not play) and
/// `false` on every other platform.
Future<bool> showWebDemoPlaybackDialogIfWeb(
  BuildContext context, {
  bool isWeb = kIsWeb,
  WebDemoLaunchUrl? launchUrlOverride,
}) async {
  if (!isWeb) return false;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => WebDemoPlaybackDialog(
      onDownload: () async {
        final opened = await (launchUrlOverride ?? _launchDownloadUrl)(
          Uri.parse(webDemoDownloadUrl),
        );
        if (!opened && dialogContext.mounted) {
          ScaffoldMessenger.of(dialogContext).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(dialogContext)!
                  .couldNotOpenDownloadPage),
            ),
          );
        }
      },
    ),
  );
  return true;
}

class WebDemoPlaybackDialog extends StatelessWidget {
  const WebDemoPlaybackDialog({super.key, this.onDownload});

  final Future<void> Function()? onDownload;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.webDemoPlaybackTitle),
      content: Text(l10n.webDemoPlaybackMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
        ElevatedButton(
          onPressed: () async {
            await onDownload?.call();
            if (context.mounted) Navigator.of(context).pop();
          },
          child: Text(l10n.webDemoDownloadApp),
        ),
      ],
    );
  }
}

/// Fallback for the player route when there is no [PlayerHelper] in
/// `state.extra`, e.g. a direct link or refresh instead of navigation
/// from a play button. On web it shows the demo dialog instead of
/// crashing on a null `extra`; elsewhere it explains the link is stale.
class PlayerRouteFallback extends StatefulWidget {
  const PlayerRouteFallback({super.key, this.isWeb = kIsWeb});

  final bool isWeb;

  @override
  State<PlayerRouteFallback> createState() => _PlayerRouteFallbackState();
}

class _PlayerRouteFallbackState extends State<PlayerRouteFallback> {
  @override
  void initState() {
    super.initState();
    if (widget.isWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          showWebDemoPlaybackDialogIfWeb(context, isWeb: widget.isWeb);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(l10n.playerLinkExpired, textAlign: TextAlign.center),
            ),
            TextButton(
              onPressed: () {
                if (Navigator.of(context).canPop()) Navigator.of(context).pop();
              },
              child: Text(l10n.goBack),
            ),
          ],
        ),
      ),
    );
  }
}
