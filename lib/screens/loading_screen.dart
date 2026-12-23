import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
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
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}
