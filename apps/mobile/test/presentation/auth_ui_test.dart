import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/routing/app_router.dart';
import 'package:mapless_ai/core/state/auth_state.dart';
import 'package:mapless_ai/core/widgets/app_button.dart';
import 'package:mapless_ai/features/auth/repositories/auth_repository.dart';
import 'package:mapless_ai/features/auth/services/auth_token_storage.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/login_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/register_screen.dart';

void main() {
  group('Authentication UI & State Machine', () {
    testWidgets('LoginScreen displays all input fields cleanly without test account shortcuts', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: LoginScreen(),
          ),
        ),
      );

      expect(find.text('Welcome Back'), findsOneWidget);
      expect(find.text('Email Address'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);
      // Verify no prefilled test account shortcuts exist
      expect(find.text('Fill Test Account (Nishant)'), findsNothing);
      expect(find.text('Use Nishant'), findsNothing);
    });

    testWidgets('Login validates empty inputs and shows error messages', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: LoginScreen(),
          ),
        ),
      );

      // Tap Sign In without filling fields
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();

      expect(find.text('Please enter your email'), findsOneWidget);
      expect(find.text('Please enter your password'), findsOneWidget);
    });

    testWidgets('Manual input entry populates login form accurately', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: LoginScreen(),
          ),
        ),
      );

      final textFields = find.byType(TextFormField);
      await tester.enterText(textFields.first, 'creator@mapless.ai');
      await tester.enterText(textFields.last, 'creator123');
      await tester.pumpAndSettle();

      expect(find.text('creator@mapless.ai'), findsOneWidget);
      expect(find.text('creator123'), findsOneWidget);
    });

    testWidgets('Shows error banner when login credentials fail', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: LoginScreen(),
          ),
        ),
      );

      // Enter invalid password for known user
      await tester.enterText(find.byType(TextFormField).first, 'creator@mapless.test');
      await tester.enterText(find.byType(TextFormField).last, 'wrongpass');
      await tester.tap(find.text('Sign In'));

      // Settle auth handshake
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(find.text('Invalid email or password'), findsOneWidget);
    });

    testWidgets('RegisterScreen displays name, email, password, confirm password, and Visitor/Creator selector', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: RegisterScreen(),
          ),
        ),
      );

      expect(find.text('Create Account'), findsNWidgets(2));
      expect(find.text('Full Name'), findsOneWidget);
      expect(find.text('Email Address'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Confirm Password'), findsOneWidget);
      expect(find.text('Account Type'), findsOneWidget);
      expect(find.text('Visitor'), findsOneWidget);
      expect(find.text('Creator'), findsOneWidget);
      expect(find.text('Admin'), findsNothing);
    });

    testWidgets('Successful registration creates visitor role and updates auth state', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            initialRoute: '/register',
            routes: {
              '/register': (_) => const RegisterScreen(),
              AppRouter.home: (_) => const Scaffold(body: Text('Home Target Screen')),
            },
          ),
        ),
      );

      final textFields = find.byType(TextFormField);
      await tester.enterText(textFields.at(0), 'Nishant Tester');
      await tester.enterText(textFields.at(1), 'nishant.dev@mapless.ai');
      await tester.enterText(textFields.at(2), 'securePass123');
      await tester.enterText(textFields.at(3), 'securePass123');

      final createBtn = find.widgetWithText(AppButton, 'Create Account');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      final auth = container.read(authProvider);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.user?.name, equals('Nishant Tester'));
      expect(auth.user?.role, equals(UserRole.visitor));
      expect(find.text('Home Target Screen'), findsOneWidget);
    });

    testWidgets('Selecting Creator role during registration creates creator account', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            initialRoute: '/register',
            routes: {
              '/register': (_) => const RegisterScreen(),
              AppRouter.home: (_) => const Scaffold(body: Text('Home Target Screen')),
            },
          ),
        ),
      );

      final textFields = find.byType(TextFormField);
      await tester.enterText(textFields.at(0), 'Creator Signup');
      await tester.enterText(textFields.at(1), 'creator.signup@mapless.ai');
      await tester.enterText(textFields.at(2), 'securePass123');
      await tester.enterText(textFields.at(3), 'securePass123');

      final creatorCard = find.text('Creator');
      await tester.ensureVisible(creatorCard);
      await tester.tap(creatorCard);
      await tester.pumpAndSettle();

      final createBtn = find.widgetWithText(AppButton, 'Create Account');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      final auth = container.read(authProvider);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.user?.role, equals(UserRole.creator));
      expect(find.text('Home Target Screen'), findsOneWidget);
    });

    testWidgets('Registration shows validation error for mismatched passwords and backend duplicate email error', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: RegisterScreen(),
          ),
        ),
      );

      final textFields = find.byType(TextFormField);
      await tester.enterText(textFields.at(0), 'Duplicate User');
      await tester.enterText(textFields.at(1), 'creator@mapless.test');
      await tester.enterText(textFields.at(2), 'Password123');
      await tester.enterText(textFields.at(3), 'Mismatch123');

      final createBtn = find.widgetWithText(AppButton, 'Create Account');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match'), findsOneWidget);

      await tester.enterText(textFields.at(3), 'Password123');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      expect(find.text('An account with this email already exists'), findsOneWidget);
      expect(container.read(authProvider).isAuthenticated, isFalse);
    });

    test('Logout clears user and transitions to unauthenticated state', () async {
      final controller = AuthController(
        repository: InMemoryAuthRepository(),
        tokenStorage: InMemoryAuthTokenStorage(),
      );
      expect(controller.state.status, equals(AuthStatus.initial));

      await controller.login('creator@mapless.test', 'Password123');
      expect(controller.state.isAuthenticated, isTrue);

      await controller.logout();
      expect(controller.state.status, equals(AuthStatus.unauthenticated));
      expect(controller.state.user, isNull);
    });
  });
}
