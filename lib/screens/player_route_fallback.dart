import 'package:flutter/foundation.dart';
import 'package:jellyflix/components/web_demo_playback_dialog.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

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
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
              },
              child: Text(l10n.goBack),
            ),
          ],
        ),
      ),
    );
  }
}
