import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/models/auth_models.dart';
import '../../features/auth/repositories/auth_repository.dart';
import '../../features/auth/services/auth_token_storage.dart';
import '../errors/exceptions.dart';
import '../networking/api_client.dart';

export '../../features/auth/models/auth_models.dart';

enum AuthStatus { initial, loading, authenticated, unauthenticated, error }

enum WorkspaceMode { creator, visitor }

class AuthState {
  final AuthStatus status;
  final AppUser? user;
  final String? accessToken;
  final String? errorMessage;
  final WorkspaceMode? preferredWorkspace;

  const AuthState({
    this.status = AuthStatus.initial,
    this.user,
    this.accessToken,
    this.errorMessage,
    this.preferredWorkspace,
  });

  bool get isAuthenticated => status == AuthStatus.authenticated && user != null;
  bool get isLoading => status == AuthStatus.loading;
  bool get canSwitchWorkspace =>
      isAuthenticated && user?.role.canCreateOrEditMaps == true;
  WorkspaceMode get workspaceMode => canSwitchWorkspace
      ? (preferredWorkspace ?? WorkspaceMode.creator)
      : WorkspaceMode.visitor;
  bool get isCreatorWorkspace => workspaceMode == WorkspaceMode.creator;

  AuthState copyWith({
    AuthStatus? status,
    AppUser? user,
    String? accessToken,
    String? errorMessage,
    WorkspaceMode? preferredWorkspace,
    bool clearUser = false,
    bool clearToken = false,
    bool clearError = false,
    bool clearWorkspace = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: clearUser ? null : (user ?? this.user),
      accessToken: clearToken ? null : (accessToken ?? this.accessToken),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      preferredWorkspace: clearWorkspace
          ? null
          : (preferredWorkspace ?? this.preferredWorkspace),
    );
  }
}

bool _isFlutterTestEnvironment() {
  if (kIsWeb) return false;
  try {
    return Platform.environment.containsKey('FLUTTER_TEST');
  } catch (_) {
    return false;
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient();
});

final authTokenStorageProvider = Provider<AuthTokenStorage>((ref) {
  if (_isFlutterTestEnvironment()) {
    return InMemoryAuthTokenStorage();
  }
  return SecureAuthTokenStorage();
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  if (_isFlutterTestEnvironment()) {
    return InMemoryAuthRepository();
  }
  return ApiAuthRepository(ref.watch(apiClientProvider));
});

class AuthController extends StateNotifier<AuthState> {
  final AuthRepository _repository;
  final AuthTokenStorage _tokenStorage;
  final ApiClient? _apiClient;
  Future<bool>? _refreshInFlight;

  AuthController({
    required AuthRepository repository,
    required AuthTokenStorage tokenStorage,
    ApiClient? apiClient,
  })  : _repository = repository,
        _tokenStorage = tokenStorage,
        _apiClient = apiClient,
        super(const AuthState()) {
    _bindApiClientAuth();
  }

  void _bindApiClientAuth() {
    String? readToken() => state.accessToken;
    Future<bool> refreshCb() => refreshAccessToken();
    _apiClient?.configureAuth(
      tokenProvider: readToken,
      onUnauthorizedRefresh: refreshCb,
    );
    ApiClient.configureDefaultAuth(
      tokenProvider: readToken,
      onUnauthorizedRefresh: refreshCb,
    );
  }

  Future<void> checkAuthStatus() async {
    state = state.copyWith(status: AuthStatus.loading, clearError: true);
    try {
      final accessToken = await _tokenStorage.readAccessToken();
      final refreshToken = await _tokenStorage.readRefreshToken();

      if ((accessToken == null || accessToken.isEmpty) &&
          (refreshToken == null || refreshToken.isEmpty)) {
        state = const AuthState(status: AuthStatus.unauthenticated);
        return;
      }

      if (accessToken != null && accessToken.isNotEmpty) {
        state = state.copyWith(accessToken: accessToken);
        final user = await _repository.getCurrentUser();
        state = AuthState(
          status: AuthStatus.authenticated,
          user: user,
          accessToken: state.accessToken,
        );
        return;
      }

      final refreshed = await refreshAccessToken();
      if (!refreshed) {
        state = const AuthState(status: AuthStatus.unauthenticated);
      }
    } catch (_) {
      await _tokenStorage.clearTokens();
      state = const AuthState(status: AuthStatus.unauthenticated);
    }
  }

  Future<bool> login(String email, String password) async {
    if (email.trim().isEmpty || password.isEmpty) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: 'Please enter both email and password.',
      );
      return false;
    }

    state = state.copyWith(status: AuthStatus.loading, clearError: true);
    try {
      final session = await _repository.login(email: email, password: password);
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(
        status: AuthStatus.authenticated,
        user: session.user,
        accessToken: session.accessToken,
        preferredWorkspace: state.preferredWorkspace,
      );
      return true;
    } on AppException catch (e) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: e.message,
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: 'Login failed: $e',
      );
      return false;
    }
  }

  /// Public registration supports Visitor or Creator accounts; backend enforces allowlist.
  Future<bool> register(
    String name,
    String email,
    String password, {
    UserRole role = UserRole.visitor,
  }) async {
    if (name.trim().isEmpty || email.trim().isEmpty || password.isEmpty) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: 'All fields are required.',
      );
      return false;
    }

    state = state.copyWith(status: AuthStatus.loading, clearError: true);
    try {
      final session = await _repository.register(
        name: name,
        email: email,
        password: password,
        role: role,
      );
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(
        status: AuthStatus.authenticated,
        user: session.user,
        accessToken: session.accessToken,
        preferredWorkspace: state.preferredWorkspace,
      );
      return true;
    } on AppException catch (e) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: e.message,
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: 'Registration failed: $e',
      );
      return false;
    }
  }

  Future<bool> refreshAccessToken() {
    if (_refreshInFlight != null) {
      return _refreshInFlight!;
    }
    _refreshInFlight = _performRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
    return _refreshInFlight!;
  }

  Future<bool> _performRefresh() async {
    try {
      final refreshToken = await _tokenStorage.readRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        await _tokenStorage.clearTokens();
        state = const AuthState(status: AuthStatus.unauthenticated);
        return false;
      }

      final session = await _repository.refreshSession(refreshToken);
      await _tokenStorage.saveTokens(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
      );
      state = AuthState(
        status: AuthStatus.authenticated,
        user: session.user,
        accessToken: session.accessToken,
        preferredWorkspace: state.preferredWorkspace,
      );
      return true;
    } catch (_) {
      await _tokenStorage.clearTokens();
      state = const AuthState(status: AuthStatus.unauthenticated);
      return false;
    }
  }

  Future<void> logout() async {
    final refreshToken = await _tokenStorage.readRefreshToken();
    try {
      await _repository.logout(refreshToken: refreshToken);
    } catch (_) {
      // Best-effort server revocation; always clear local session.
    } finally {
      await _tokenStorage.clearTokens();
      state = const AuthState(status: AuthStatus.unauthenticated);
    }
  }

  void setWorkspaceMode(WorkspaceMode mode) {
    if (state.user?.role.canCreateOrEditMaps != true) {
      return;
    }
    state = state.copyWith(preferredWorkspace: mode);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }
}

final authProvider = StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(
    repository: ref.watch(authRepositoryProvider),
    tokenStorage: ref.watch(authTokenStorageProvider),
    apiClient: ref.watch(apiClientProvider),
  );
});
