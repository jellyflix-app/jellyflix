import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';
import 'package:jellyflix/models/auth_state.dart';
import 'package:jellyflix/models/screen_paths.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:material_ui/material_ui.dart';

class LoadingScreen extends ConsumerWidget {
  const LoadingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(authStateProvider, (_, next) {
      if (next != AuthState.loggedOut) return;
      final user = ref.read(authProvider).savedProfile();
      final server = user?.serverAdress;
      if (server == null) {
        context.go(ScreenPaths.login);
        return;
      }
      // Profiles without a saved password signed in with Quick Connect.
      context.pushReplacementNamed(
        user!.password == null
            ? LoginRouteNames.quickConnect
            : LoginRouteNames.password,
        pathParameters: {'server': server},
      );
    });
    if (ref.watch(authStateProvider) == AuthState.offline) {
      return const _ServerUnreachable();
    }
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

class _ServerUnreachable extends ConsumerWidget {
  const _ServerUnreachable();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final server = ref.read(authProvider).savedProfile()?.serverAdress;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Icon(Icons.cloud_off_rounded, size: 50),
                const SizedBox(height: 20),
                Text(
                  l10n.serverUnreachable,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (server != null) ...[
                  const SizedBox(height: 10),
                  Text(server, textAlign: TextAlign.center),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  autofocus: true,
                  onPressed: () {
                    // Back to the spinner until the new check has a result.
                    ref.read(authStateProvider.notifier).state =
                        AuthState.unknown;
                    ref.read(updateServerReachableProvider);
                  },
                  child: Text(l10n.retry),
                ),
                if (!kIsWeb)
                  TextButton(
                    onPressed: () => context.go(ScreenPaths.downloads),
                    child: Text(l10n.downloads),
                  ),
                TextButton(
                  onPressed: () {
                    ref.read(authProvider).updateCurrentProfileId(null);
                    context.go(ScreenPaths.login);
                  },
                  child: Text(l10n.changeProfile),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
