import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/models/auth_state.dart';

import 'package:jellyflix/components/responsive_navigation_bar.dart';
import 'package:jellyflix/models/screen_paths.dart';
import 'package:jellyflix/providers/auth_provider.dart';
import 'package:jellyflix/providers/connectivity_provider.dart';
import 'package:jellyflix/providers/logger_provider.dart';
import 'package:jellyflix/screens/detail_screen.dart';
import 'package:jellyflix/screens/download_screen.dart';
import 'package:jellyflix/screens/home_screen.dart';
import 'package:jellyflix/screens/library_screen.dart';
import 'package:jellyflix/screens/loading_screen.dart';
import 'package:jellyflix/screens/login_password_screen.dart';
import 'package:jellyflix/screens/login_quickconnect_screen.dart';
import 'package:jellyflix/screens/login_wrapper_screen.dart';
import 'package:jellyflix/screens/profile_screen.dart';
import 'package:jellyflix/screens/search_screen.dart';
import 'package:jellyflix/screens/player_screen.dart';
import 'package:jellyflix/screens/player_route_fallback.dart';
import 'package:jellyflix/services/player_helper.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final shellNavigatorKey = GlobalKey<NavigatorState>();

class AppRouter {
  GoRouter get router => _goRouter;

  late Ref _ref;

  AppRouter(Ref ref) {
    _ref = ref;
  }

  late final GoRouter _goRouter = GoRouter(
    debugLogDiagnostics: true,
    initialLocation: ScreenPaths.login,
    routes: [
      StatefulShellRoute.indexedStack(
          builder: (context, state, child) => Scaffold(
                body: child,
              ),
          //navigatorKey: shellNavigatorKey,
          pageBuilder: (context, state, child) {
            return NoTransitionPage(
                child: ResponsiveNavigationBar(
              navigationShell: child,
            ));
          },
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  caseSensitive: false,
                  path: ScreenPaths.home,
                  pageBuilder: (context, state) =>
                      buildPageWithDefaultTransition(
                    context: context,
                    state: state,
                    child: const HomeScreen(),
                  ),
                  routes: [
                    ...buildSharedRoutes(ScreenPaths.home),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  caseSensitive: false,
                  path: ScreenPaths.search,
                  pageBuilder: (context, state) =>
                      buildPageWithDefaultTransition(
                    context: context,
                    state: state,
                    child: const SearchScreen(),
                  ),
                  routes: [
                    ...buildSharedRoutes(ScreenPaths.search),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  caseSensitive: false,
                  path: ScreenPaths.downloads,
                  pageBuilder: (context, state) =>
                      buildPageWithDefaultTransition(
                    context: context,
                    state: state,
                    child: const DownloadScreen(),
                  ),
                  routes: [
                    ...buildSharedRoutes(ScreenPaths.downloads),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  caseSensitive: false,
                  name: ScreenPaths.library,
                  path: ScreenPaths.library,
                  pageBuilder: (context, state) =>
                      buildPageWithDefaultTransition(
                    context: context,
                    state: state,
                    child: LibraryScreen(
                      filterTypeParam: state.uri.queryParameters['filterType'],
                      genreFilterParam:
                          state.uri.queryParameters['genreFilter'],
                      pageNumberParam: state.uri.queryParameters['pageNumber'],
                      sortOrderParam: state.uri.queryParameters['sortOrder'],
                      sortTypeParam: state.uri.queryParameters['sortType'],
                      libraryParam: state.uri.queryParameters['library'],
                    ),
                  ),
                  routes: [
                    ...buildSharedRoutes(ScreenPaths.library),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  caseSensitive: false,
                  path: ScreenPaths.profile,
                  pageBuilder: (context, state) =>
                      buildPageWithDefaultTransition(
                    context: context,
                    state: state,
                    child: const ProfileScreen(),
                  ),
                  routes: [
                    ...buildSharedRoutes(ScreenPaths.profile),
                  ],
                ),
              ],
            ),
          ]),
      GoRoute(
        caseSensitive: false,
        path: ScreenPaths.login,
        pageBuilder: (context, state) => buildPageWithDefaultTransition(
          context: context,
          state: state,
          child: const LoginWrapperScreen(),
        ),
      ),
      GoRoute(
        caseSensitive: false,
        path: '${ScreenPaths.login}/:server/${LoginRouteNames.password}',
        name: LoginRouteNames.password,
        pageBuilder: (context, state) => buildPageWithDefaultTransition(
          context: context,
          state: state,
          maintainState: false,
          child: LoginPasswordScreen(
              serverAddress: state.pathParameters['server']!),
        ),
      ),
      GoRoute(
        caseSensitive: false,
        path: '${ScreenPaths.login}/:server/${LoginRouteNames.quickConnect}',
        name: LoginRouteNames.quickConnect,
        pageBuilder: (context, state) => buildPageWithDefaultTransition(
          context: context,
          state: state,
          maintainState: false,
          child: LoginQuickConnectScreen(
              serverAddress: state.pathParameters['server']!),
        ),
      ),
      GoRoute(
          caseSensitive: false,
          path: ScreenPaths.loading,
          pageBuilder: (context, state) => buildPageWithDefaultTransition(
              context: context, state: state, child: const LoadingScreen())),
    ],
    errorBuilder: (context, state) {
      //TODO Add 404 screen
      _ref.read(loggerProvider).error("Router: ${state.error}");
      return const LoadingScreen();
    },
    redirect: (context, state) async {
      final isGoingToOfflinePlayer = state.matchedLocation ==
          '${ScreenPaths.downloads}/${ScreenPaths.player}';
      final isGoingToDownloads = state.matchedLocation == ScreenPaths.downloads;
      final isGoingToLogin = state.matchedLocation == ScreenPaths.login ||
          state.matchedLocation.startsWith('${ScreenPaths.login}/');
      final isGoingToLoading = state.matchedLocation == ScreenPaths.loading;
      final isGoingToProfile = state.matchedLocation == ScreenPaths.profile;
      final isConnected =
          await _ref.read(connectivityProvider).checkConnectivityOnce();

      // start connection check
      _ref.read(updateServerReachableProvider);

      if (isConnected &&
          (_ref.read(authStateProvider.notifier).state == AuthState.loggedIn ||
              _ref.read(authStateProvider.notifier).state ==
                  AuthState.loggedOut ||
              _ref.read(authStateProvider.notifier).state ==
                  AuthState.unknown)) {
        if ((isGoingToLogin || isGoingToLoading) &&
            _ref.read(authStateProvider.notifier).state == AuthState.loggedIn) {
          return ScreenPaths.home;
        } else if (!isGoingToLogin &&
            !isGoingToLoading &&
            _ref.read(authStateProvider.notifier).state ==
                AuthState.loggedOut) {
          return ScreenPaths.login;
        }
        return null;
      } else {
        if (!isGoingToDownloads &&
            !isGoingToOfflinePlayer &&
            !isGoingToProfile &&
            !isGoingToLogin &&
            !isGoingToLoading) {
          return ScreenPaths.downloads;
        }
        return null;
      }
    },
    refreshListenable: GoRouterRefreshStream(_ref),
    navigatorKey: navigatorKey,
  );

  CustomTransitionPage buildPageWithDefaultTransition<T>({
    required BuildContext context,
    required GoRouterState state,
    required Widget child,
    bool maintainState = true,
  }) {
    return CustomTransitionPage<T>(
      key: state.pageKey,
      child: child,
      maintainState: maintainState,
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(opacity: animation, child: child),
    );
  }

  List<GoRoute> buildSharedRoutes(String parentPath) {
    return [
      GoRoute(
        caseSensitive: false,
        name: parentPath + ScreenPaths.detail,
        path: ScreenPaths.detail,
        pageBuilder: (context, state) => CupertinoPage(
          child: DetailScreen(
            parentPath: parentPath,
            itemId: state.uri.queryParameters['id']!,
            episodeId: state.uri.queryParameters['episodeId'],
          ),
        ),
      ),
      GoRoute(
        caseSensitive: false,
        name: parentPath + ScreenPaths.player,
        path: ScreenPaths.player,
        pageBuilder: (context, state) => buildPageWithDefaultTransition(
          context: context,
          state: state,
          // A direct player URL has no `extra`; never cast a null
          // `state.extra` to PlayerHelper (crashes, and on web the
          // fallback shows the demo dialog instead of the player).
          child: state.extra is PlayerHelper
              ? PlayerScreen(
                  startTimeTicks: int.parse(
                      state.uri.queryParameters['startTimeTicks'] ?? "0"),
                  playerHelper: state.extra as PlayerHelper,
                  title: state.uri.queryParameters['title'] ?? "",
                )
              : const PlayerRouteFallback(),
        ),
      ),
    ];
  }
}

class GoRouterRefreshStream extends ChangeNotifier {
  final Ref _ref;
  GoRouterRefreshStream(this._ref) {
    _ref.watch(authStateStreamControllerProvider).stream.listen((event) {
      notifyListeners();
    });
  }
}
