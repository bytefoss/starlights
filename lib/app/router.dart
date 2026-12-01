import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/home/home_shell.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/play/play_screen.dart';
import '../features/presets/presets_screen.dart';
import '../features/schedule/schedule_screen.dart';
import '../features/setup/setup_screen.dart';
import '../features/style/style_screen.dart';

class AppRoutes {
  AppRoutes._();
  static const String style = '/style';
  static const String play = '/play';
  static const String presets = '/presets';
  static const String schedule = '/schedule';
  static const String setup = '/setup';
  static const String welcome = '/welcome'; // ?only=find to just pick a star
}

/// Overridden in main(): the first-run setup until it has been finished once.
final initialLocationProvider = Provider((ref) => AppRoutes.style);

final routerProvider = Provider(
  (ref) => GoRouter(
    initialLocation: ref.watch(initialLocationProvider),
    routes: [
      GoRoute(
        path: AppRoutes.welcome,
        builder: (context, state) =>
            OnboardingScreen(isFindOnly: state.uri.queryParameters['only'] == 'find'),
      ),
      ShellRoute(
        builder: (context, state, child) => HomeShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: AppRoutes.style,
            pageBuilder: (context, state) => const NoTransitionPage(child: StyleScreen()),
          ),
          GoRoute(
            path: AppRoutes.play,
            pageBuilder: (context, state) => const NoTransitionPage(child: PlayScreen()),
          ),
          GoRoute(
            path: AppRoutes.presets,
            pageBuilder: (context, state) => const NoTransitionPage(child: PresetsScreen()),
          ),
          GoRoute(
            path: AppRoutes.schedule,
            pageBuilder: (context, state) => const NoTransitionPage(child: ScheduleScreen()),
          ),
          GoRoute(
            path: AppRoutes.setup,
            pageBuilder: (context, state) => const NoTransitionPage(child: SetupScreen()),
          ),
        ],
      ),
    ],
  ),
);
