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
