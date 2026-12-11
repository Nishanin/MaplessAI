import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/core/routing/app_router.dart';
import 'package:mapless_ai/core/state/auth_state.dart';
import 'package:mapless_ai/features/auth/repositories/auth_repository.dart';
import 'package:mapless_ai/features/auth/services/auth_token_storage.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/login_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/profile_screen.dart';

void main() {
  group('AuthController & Token Storage', () {
    test('checkAuthStatus transitions to unauthenticated when no tokens are stored', () async {
      final storage = InMemoryAuthTokenStorage();
      final repo = InMemoryAuthRepository();
      final controller = AuthController(repository: repo, tokenStorage: storage);

      await controller.checkAuthStatus();
      expect(controller.state.status, equals(AuthStatus.unauthenticated));
      expect(controller.state.user, isNull);
    });

    test('login persists tokens and checkAuthStatus restores authenticated session', () async {
      final storage = InMemoryAuthTokenStorage();
      final repo = InMemoryAuthRepository();
      final controller = AuthController(repository: repo, tokenStorage: storage);

      final ok = await controller.login('creator@mapless.test', 'Password123');
      expect(ok, isTrue);
      expect(controller.state.status, equals(AuthStatus.authenticated));
      expect(controller.state.user?.role, equals(UserRole.creator));
      expect(await storage.readAccessToken(), isNotNull);
      expect(await storage.readRefreshToken(), isNotNull);

      final restored = AuthController(repository: repo, tokenStorage: storage);
      await restored.checkAuthStatus();
      expect(restored.state.status, equals(AuthStatus.authenticated));
      expect(restored.state.user?.email, equals('creator@mapless.test'));
    });

    test('refreshAccessToken rotates tokens and clears session if refresh fails', () async {
      final storage = InMemoryAuthTokenStorage();
      final repo = InMemoryAuthRepository();
      final controller = AuthController(repository: repo, tokenStorage: storage);

      await controller.login('visitor@mapless.test', 'Password123');
      final refreshed = await controller.refreshAccessToken();
      expect(refreshed, isTrue);
      expect(controller.state.accessToken, startsWith('mock-access-refreshed-'));

      // Logout clears tokens; subsequent refresh must fail cleanly
      await controller.logout();
      final refreshAfterLogout = await controller.refreshAccessToken();
      expect(refreshAfterLogout, isFalse);
      expect(controller.state.status, equals(AuthStatus.unauthenticated));
    });

    test('register with creator role persists creator session across checkAuthStatus', () async {
      final storage = InMemoryAuthTokenStorage();
      final repo = InMemoryAuthRepository();
      final controller = AuthController(repository: repo, tokenStorage: storage);

      final ok = await controller.register(
        'New Creator',
        'new.creator@mapless.test',
        'Password123',
        role: UserRole.creator,
      );
      expect(ok, isTrue);
      expect(controller.state.user?.role, equals(UserRole.creator));

      final restored = AuthController(repository: repo, tokenStorage: storage);
      await restored.checkAuthStatus();
      expect(restored.state.status, equals(AuthStatus.authenticated));
      expect(restored.state.user?.role, equals(UserRole.creator));
    });
  });

  group('ApiClient Auth Header & 401 Refresh', () {
    test('attaches Bearer token and retries once after 401 refresh', () async {
      var currentToken = 'expired-token';
      var callCount = 0;

      final mockHttp = MockClient((request) async {
        callCount++;
        if (request.headers['Authorization'] == 'Bearer expired-token') {
          return http.Response(
            jsonEncode({'error': {'message': 'Token expired', 'code': 'TOKEN_EXPIRED'}}),
            401,
          );
        }
        if (request.headers['Authorization'] == 'Bearer fresh-token') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Unauthorized', 401);
      });

      final client = ApiClient(
        client: mockHttp,
        baseUrl: 'http://localhost:3000',
        tokenProvider: () => currentToken,
        onUnauthorizedRefresh: () async {
          currentToken = 'fresh-token';
          return true;
        },
      );

      final result = await client.get('http://localhost:3000/api/v1/auth/me');
      expect(result['ok'], isTrue);
      expect(callCount, equals(2));
    });
  });

  group('AppRouter Guards & Profile RBAC', () {
    testWidgets('unauthenticated user navigating to creator route is guarded to LoginScreen', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            onGenerateRoute: AppRouter.generateRoute,
            initialRoute: AppRouter.creator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('visitor user navigating to creator route sees Access Restricted', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(authProvider.notifier).login('visitor@mapless.test', 'Password123');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            onGenerateRoute: AppRouter.generateRoute,
            initialRoute: AppRouter.creator,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Access Restricted'), findsOneWidget);
    });

    testWidgets('ProfileScreen hides self-service role switcher and shows admin management only for admins', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(authProvider.notifier).login('visitor@mapless.test', 'Password123');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SegmentedButton<UserRole>), findsNothing);
      expect(find.text('Manage User Roles'), findsNothing);

      await container.read(authProvider.notifier).login('admin@mapless.test', 'Password123');
      await tester.pumpAndSettle();

      expect(find.text('Manage User Roles'), findsOneWidget);
    });
  });
}
