import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/state/auth_state.dart';
import 'package:mapless_ai/features/auth/repositories/auth_repository.dart';
import 'package:mapless_ai/features/auth/services/auth_token_storage.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/home_shell_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/login_screen.dart';
import 'package:mapless_ai/main.dart';

void main() {
  testWidgets('MapLess AI unauthenticated startup redirects to LoginScreen', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MapLessApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('MapLess AI'), findsWidgets);
    expect(find.text('Sign In'), findsOneWidget);
  });

  testWidgets('MapLess AI authenticated startup renders HomeShellScreen', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(
            (ref) => AuthController(
              repository: InMemoryAuthRepository(),
              tokenStorage: InMemoryAuthTokenStorage(),
            )..state = const AuthState(
                status: AuthStatus.authenticated,
                user: AppUser(
                  id: 'usr-smoke-1',
                  name: 'Smoke Visitor',
                  email: 'visitor@mapless.test',
                  role: UserRole.visitor,
                ),
                accessToken: 'smoke-token',
              ),
          ),
        ],
        child: const MapLessApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HomeShellScreen), findsOneWidget);
    expect(find.text('MapLess AI'), findsWidgets);
  });
}
