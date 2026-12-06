import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/navigation_request_model.dart';

/// Persistence contract for [NavigationPreferencesModel].
abstract class NavigationPreferencesStorage {
  NavigationPreferencesModel? loadSync();
  Future<NavigationPreferencesModel?> load();
  Future<void> save(NavigationPreferencesModel preferences);
  Future<void> clear();
}

/// In-memory preferences store for isolated tests and web/ephemeral fallback.
class InMemoryNavigationPreferencesStorage
    implements NavigationPreferencesStorage {
  NavigationPreferencesModel? _cached;

  InMemoryNavigationPreferencesStorage([this._cached]);

  @override
  NavigationPreferencesModel? loadSync() => _cached;

  @override
  Future<NavigationPreferencesModel?> load() async => _cached;

  @override
  Future<void> save(NavigationPreferencesModel preferences) async {
    _cached = preferences;
  }

  @override
  Future<void> clear() async {
    _cached = null;
  }
}

/// JSON file-backed storage persisting [NavigationPreferencesModel] across app restarts.
class JsonFileNavigationPreferencesStorage
    implements NavigationPreferencesStorage {
  final File file;

  JsonFileNavigationPreferencesStorage(this.file);

  /// Resolves the default on-device JSON preferences file under [Directory.systemTemp].
  factory JsonFileNavigationPreferencesStorage.defaultLocation() {
    final sep = Platform.pathSeparator;
    final path =
        '${Directory.systemTemp.path}${sep}mapless_ai_navigation_preferences.json';
    return JsonFileNavigationPreferencesStorage(File(path));
  }

  @override
  NavigationPreferencesModel? loadSync() {
    try {
      if (!file.existsSync()) return null;
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return NavigationPreferencesModel.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<NavigationPreferencesModel?> load() async => loadSync();

  @override
  Future<void> save(NavigationPreferencesModel preferences) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(preferences.toJson()));
    } catch (_) {
      // Ignore storage write failures cleanly (e.g. read-only sandbox).
    }
  }

  @override
  Future<void> clear() async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }
}

/// Application-wide persisted navigation preferences controller.
/// Uses [NavigationPreferencesModel] directly as the authoritative model.
class NavigationPreferencesController
    extends StateNotifier<NavigationPreferencesModel> {
  final NavigationPreferencesStorage _storage;

  NavigationPreferencesController({
    NavigationPreferencesStorage? storage,
    NavigationPreferencesModel? initialPreferences,
    bool autoLoad = true,
  }) : _storage = storage ?? InMemoryNavigationPreferencesStorage(),
       super(
         initialPreferences ??
             (autoLoad ? storage?.loadSync() : null) ??
             const NavigationPreferencesModel(),
       ) {
    if (autoLoad && initialPreferences == null) {
      _hydrateAsync();
    }
  }

  Future<void> _hydrateAsync() async {
    final loaded = await _storage.load();
    if (loaded != null && loaded != state && mounted) {
      state = loaded;
    }
  }

  Future<void> updatePreferences(NavigationPreferencesModel next) async {
    if (next == state) return;
    state = next;
    await _storage.save(next);
  }

  Future<void> setAccessible(bool value) =>
      updatePreferences(state.copyWith(accessible: value));

  Future<void> setAvoidStairs(bool value) =>
      updatePreferences(state.copyWith(avoidStairs: value));

  Future<void> setAvoidBlockedEdges(bool value) =>
      updatePreferences(state.copyWith(avoidBlockedEdges: value));

  Future<void> setEmergencyMode(bool value) =>
      updatePreferences(state.copyWith(emergencyMode: value));

  Future<void> resetToDefaults() async {
    const defaults = NavigationPreferencesModel();
    state = defaults;
    await _storage.save(defaults);
  }
}

bool _isTestEnvironment() {
  if (kIsWeb) return false;
  return Platform.environment.containsKey('FLUTTER_TEST');
}

/// Overridable persistence backend for [navigationPreferencesProvider].
final navigationPreferencesStorageProvider =
    Provider<NavigationPreferencesStorage>((ref) {
      if (kIsWeb || _isTestEnvironment()) {
        return InMemoryNavigationPreferencesStorage();
      }
      return JsonFileNavigationPreferencesStorage.defaultLocation();
    });

/// Authoritative Riverpod provider holding persisted [NavigationPreferencesModel].
final navigationPreferencesProvider = StateNotifierProvider<
  NavigationPreferencesController,
  NavigationPreferencesModel
>((ref) {
  final storage = ref.watch(navigationPreferencesStorageProvider);
  return NavigationPreferencesController(storage: storage);
});
