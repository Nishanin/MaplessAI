/// Networking and API constants
abstract final class ApiConstants {
  // Backend base URL (defaults to physical Android dev LAN IP; override via --dart-define=API_BASE_URL=...)
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.215.58.176:3000',
  );
  static const String emulatorBaseUrl = 'http://10.0.2.2:3000';
  static const String localhostBaseUrl = 'http://localhost:3000';

  static const String healthEndpoint = '/health';
  static const String authPrefix = '/api/v1/auth';
  static const String mappingPrefix = '/api/v1/mapping';
  static const String navigationPrefix = '/api/v1/navigation';
  static const String aiPrefix = '/api/v1/ai';
  static const String versioningPrefix = '/api/v1/versioning';

  static const Duration defaultTimeout = Duration(seconds: 15);
}
