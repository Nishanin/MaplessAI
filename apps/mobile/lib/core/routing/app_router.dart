import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../state/auth_state.dart';
import '../theme/app_typography.dart';
import '../../features/mapping/presentation/screens/ai_chat_screen.dart';
import '../../features/mapping/presentation/screens/building_overview_screen.dart';
import '../../features/mapping/presentation/screens/buildings_screen.dart';
import '../../features/mapping/presentation/screens/creator_editor_screen.dart';
import '../../features/mapping/presentation/screens/creator_mapping_screen.dart';
import '../../features/mapping/presentation/screens/creator_preview_screen.dart';
import '../../features/mapping/presentation/screens/creator_publish_screen.dart';
import '../../features/mapping/presentation/screens/home_screen.dart';
import '../../features/mapping/presentation/screens/home_shell_screen.dart';
import '../../features/mapping/presentation/screens/login_screen.dart';
import '../../features/mapping/presentation/screens/map_view_screen.dart';
import '../../features/mapping/presentation/screens/navigation_screen.dart';
import '../../features/mapping/presentation/screens/profile_screen.dart';
import '../../features/mapping/presentation/screens/qr_scan_screen.dart';
import '../../features/mapping/presentation/screens/register_screen.dart';
import '../../features/mapping/presentation/screens/settings_screen.dart';
import '../../features/mapping/presentation/screens/splash_screen.dart';
import '../../features/mapping/presentation/screens/version_history_screen.dart';
import '../../features/diagnostics/presentation/screens/sensor_diagnostics_screen.dart';
import '../../features/mapping/presentation/screens/visitor_screen.dart';
import 'invalid_route_screen.dart';

/// Centralized Application Router
/// Owner: Nishant (Phase 2 — Application Routing)
abstract final class AppRouter {
  // Navigation key for programmatic transitions
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  // Major Destinations
  static const String splash = '/splash';
  static const String login = '/login';
  static const String register = '/register';
  static const String auth = '/auth';

  static const String home = '/';
  static const String homeShell = '/home-shell';
  static const String dashboard = '/dashboard';

  static const String buildings = '/buildings';
  static const String buildingOverview = '/buildings/overview';
  static const String creator = '/creator';
  static const String creatorEditor = '/creator/editor';
  static const String creatorPreview = '/creator/preview';
  static const String creatorPublish = '/creator/publish';
  static const String visitor = '/visitor';
  static const String scanQr = '/scan-qr';

  static const String map = '/map';
  static const String mapView = '/map-view';

  static const String navigation = '/navigation';

  static const String aiAssistant = '/ai-assistant';
  static const String aiChat = '/ai-chat';

  static const String versionHistory = '/version-history';
  static const String versioning = '/versioning';

  static const String profile = '/profile';
  static const String settings = '/settings';
  static const String settingsRoute = '/settings';
  static const String sensorDiagnostics = '/sensor-diagnostics';

  /// Generates application routes based on incoming [routeSettings]
  static Route<dynamic> generateRoute(RouteSettings routeSettings) {
    switch (routeSettings.name) {
      case splash:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const SplashScreen(),
        );

      case login:
      case auth:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const LoginScreen(),
        );

      case register:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const RegisterScreen(),
        );

      case home:
      case homeShell:
        final tabIndex = routeSettings.arguments is int
            ? routeSettings.arguments as int
            : 0;
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => _AuthGuard(child: HomeShellScreen(initialTabIndex: tabIndex)),
        );

      case dashboard:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: HomeScreen()),
        );

      case buildings:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: BuildingsScreen()),
        );

      case buildingOverview:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: BuildingOverviewScreen()),
        );

      case creator:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(
            requireCreator: true,
            child: CreatorMappingScreen(),
          ),
        );

      case creatorEditor:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(
            requireCreator: true,
            child: CreatorEditorScreen(),
          ),
        );

      case creatorPreview:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(
            requireCreator: true,
            child: CreatorPreviewScreen(),
          ),
        );

      case creatorPublish:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(
            requireCreator: true,
            child: CreatorPublishScreen(),
          ),
        );

      case visitor:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: VisitorScreen()),
        );

      case map:
      case mapView:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: MapViewScreen()),
        );

      case navigation:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: NavigationScreen()),
        );

      case aiAssistant:
      case aiChat:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: AiChatScreen()),
        );

      case versionHistory:
      case versioning:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(
            requireCreator: true,
            child: VersionHistoryScreen(),
          ),
        );

      case profile:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: ProfileScreen()),
        );

      case settings:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: SettingsScreen()),
        );

      case sensorDiagnostics:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: SensorDiagnosticsScreen()),
        );

      case scanQr:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => const _AuthGuard(child: QrScanScreen()),
        );

      default:
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (_) => InvalidRouteScreen(routeName: routeSettings.name),
        );
    }
  }
}

class _AuthGuard extends ConsumerWidget {
  final Widget child;
  final bool requireCreator;

  const _AuthGuard({
    required this.child,
    this.requireCreator = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);

    if (!authState.isAuthenticated) {
      return const LoginScreen();
    }

    if (requireCreator && authState.user?.role.canCreateOrEditMaps != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Access Restricted')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 48, color: AppColors.error),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Creator or Administrator permissions are required to access this screen.',
                  style: AppTypography.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.lg),
                ElevatedButton(
                  onPressed: () => Navigator.of(context).pushReplacementNamed(AppRouter.home),
                  child: const Text('Return Home'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return child;
  }
}
