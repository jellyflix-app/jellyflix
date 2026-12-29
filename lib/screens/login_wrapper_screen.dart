import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:jellyflix/screens/login_screen.dart';
import 'package:jellyflix/screens/profile_selection_screen.dart';

class LoginWrapperScreen extends HookConsumerWidget {
  const LoginWrapperScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // This screen stays alive below the sign-in screens, so it has to follow
    // the provider to notice new profiles. The previous list is kept while
    // reloading, which also keeps the address typed into the login screen.
    final profiles = ref.watch(allProfilesProvider).valueOrNull;
    if (profiles == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return profiles.isEmpty
        ? const LoginScreen()
        : const ProfileSelectionScreen();
  }
}
