import '../../../core/errors/exceptions.dart';
import '../../../core/networking/api_client.dart';
import '../../../core/networking/api_endpoints.dart';
import '../models/auth_models.dart';

abstract class AuthRepository {
  Future<AuthSession> register({
    required String name,
    required String email,
    required String password,
    UserRole role = UserRole.visitor,
  });

  Future<AuthSession> login({
    required String email,
    required String password,
  });

  Future<AppUser> getCurrentUser();

  Future<AuthSession> refreshSession(String refreshToken);

  Future<void> logout({String? refreshToken});

  Future<List<AppUser>> listUsers();

  Future<AppUser> updateUserRole(String userId, UserRole role);

  Future<AppUser> updateUserStatus(String userId, bool isActive);
}

class ApiAuthRepository implements AuthRepository {
  final ApiClient _apiClient;

  ApiAuthRepository(this._apiClient);

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String password,
    UserRole role = UserRole.visitor,
  }) async {
    final publicRole = role == UserRole.creator ? 'creator' : 'visitor';
    final json = await _apiClient.post(
      ApiEndpoints.authRegister(_apiClient.baseUrl),
      {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
        'role': publicRole,
      },
    );
    return AuthSession(
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      accessToken: json['accessToken'] as String,
      refreshToken: json['refreshToken'] as String,
    );
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final json = await _apiClient.post(
      ApiEndpoints.authLogin(_apiClient.baseUrl),
      {'email': email.trim(), 'password': password},
    );
    return AuthSession(
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      accessToken: json['accessToken'] as String,
      refreshToken: json['refreshToken'] as String,
    );
  }

  @override
  Future<AppUser> getCurrentUser() async {
    final json = await _apiClient.get(ApiEndpoints.authMe(_apiClient.baseUrl));
    return AppUser.fromJson(json['user'] as Map<String, dynamic>);
  }

  @override
  Future<AuthSession> refreshSession(String refreshToken) async {
    final json = await _apiClient.post(
      ApiEndpoints.authRefresh(_apiClient.baseUrl),
      {'refreshToken': refreshToken},
    );
    return AuthSession(
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      accessToken: json['accessToken'] as String,
      refreshToken: json['refreshToken'] as String,
    );
  }

  @override
  Future<void> logout({String? refreshToken}) async {
    await _apiClient.post(
      ApiEndpoints.authLogout(_apiClient.baseUrl),
      {'refreshToken': ?refreshToken},
    );
  }

  @override
  Future<List<AppUser>> listUsers() async {
    final json = await _apiClient.get(ApiEndpoints.authUsers(_apiClient.baseUrl));
    final list = json['users'] as List<dynamic>? ?? const [];
    return list.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<AppUser> updateUserRole(String userId, UserRole role) async {
    final json = await _apiClient.patch(
      ApiEndpoints.authUserRole(_apiClient.baseUrl, userId),
      {'role': role.name},
    );
    return AppUser.fromJson(json['user'] as Map<String, dynamic>);
  }

  @override
  Future<AppUser> updateUserStatus(String userId, bool isActive) async {
    final json = await _apiClient.patch(
      ApiEndpoints.authUserStatus(_apiClient.baseUrl, userId),
      {'isActive': isActive},
    );
    return AppUser.fromJson(json['user'] as Map<String, dynamic>);
  }
}

/// Deterministic in-memory implementation for automated widget/unit tests.
class InMemoryAuthRepository implements AuthRepository {
  final Map<String, _StoredUser> _usersByEmail = {
    'creator@mapless.test': _StoredUser(
      user: const AppUser(
        id: 'u-creator-1',
        name: 'Test Creator',
        email: 'creator@mapless.test',
        role: UserRole.creator,
      ),
      password: 'Password123',
    ),
    'visitor@mapless.test': _StoredUser(
      user: const AppUser(
        id: 'u-visitor-1',
        name: 'Test Visitor',
        email: 'visitor@mapless.test',
        role: UserRole.visitor,
      ),
      password: 'Password123',
    ),
    'admin@mapless.test': _StoredUser(
      user: const AppUser(
        id: 'u-admin-1',
        name: 'Test Admin',
        email: 'admin@mapless.test',
        role: UserRole.admin,
      ),
      password: 'Password123',
    ),
  };

  AppUser? _currentUser;

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String password,
    UserRole role = UserRole.visitor,
  }) async {
    final normalized = email.trim().toLowerCase();
    if (_usersByEmail.containsKey(normalized)) {
      throw const NetworkException('An account with this email already exists', statusCode: 409);
    }
    final safeRole = role == UserRole.creator ? UserRole.creator : UserRole.visitor;
    final user = AppUser(
      id: 'u-${_usersByEmail.length + 1}',
      name: name.trim(),
      email: normalized,
      role: safeRole,
    );
    _usersByEmail[normalized] = _StoredUser(user: user, password: password);
    _currentUser = user;
    return AuthSession(
      user: user,
      accessToken: 'mock-access-${user.id}',
      refreshToken: 'mock-refresh-${user.id}',
    );
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim().toLowerCase();
    final stored = _usersByEmail[normalized];
    if (stored != null && stored.password != password) {
      throw const NetworkException('Invalid email or password', statusCode: 401);
    }
    final user = stored?.user ??
        AppUser(
          id: 'u-visitor-auto',
          name: normalized.split('@').first,
          email: normalized,
          role: UserRole.visitor,
        );
    if (!user.isActive) {
      throw const NetworkException('This account has been disabled', statusCode: 403);
    }
    _currentUser = user;
    return AuthSession(
      user: user,
      accessToken: 'mock-access-${user.id}',
      refreshToken: 'mock-refresh-${user.id}',
    );
  }

  @override
  Future<AppUser> getCurrentUser() async {
    if (_currentUser == null) {
      throw const NetworkException('Unauthenticated', statusCode: 401);
    }
    return _currentUser!;
  }

  @override
  Future<AuthSession> refreshSession(String refreshToken) async {
    if (_currentUser == null) {
      throw const NetworkException('Invalid refresh token', statusCode: 401);
    }
    return AuthSession(
      user: _currentUser!,
      accessToken: 'mock-access-refreshed-${_currentUser!.id}',
      refreshToken: 'mock-refresh-refreshed-${_currentUser!.id}',
    );
  }

  @override
  Future<void> logout({String? refreshToken}) async {
    _currentUser = null;
  }

  @override
  Future<List<AppUser>> listUsers() async {
    return _usersByEmail.values.map((e) => e.user).toList();
  }

  @override
  Future<AppUser> updateUserRole(String userId, UserRole role) async {
    for (final entry in _usersByEmail.entries) {
      if (entry.value.user.id == userId) {
        final updated = entry.value.user.copyWith(role: role);
        _usersByEmail[entry.key] = _StoredUser(user: updated, password: entry.value.password);
        return updated;
      }
    }
    throw const NetworkException('User not found', statusCode: 404);
  }

  @override
  Future<AppUser> updateUserStatus(String userId, bool isActive) async {
    for (final entry in _usersByEmail.entries) {
      if (entry.value.user.id == userId) {
        final updated = entry.value.user.copyWith(isActive: isActive);
        _usersByEmail[entry.key] = _StoredUser(user: updated, password: entry.value.password);
        return updated;
      }
    }
    throw const NetworkException('User not found', statusCode: 404);
  }
}

class _StoredUser {
  final AppUser user;
  final String password;

  const _StoredUser({required this.user, required this.password});
}
