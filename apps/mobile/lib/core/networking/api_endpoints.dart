import '../constants/api_constants.dart';

abstract final class ApiEndpoints {
  static String health(String baseUrl) => '$baseUrl${ApiConstants.healthEndpoint}';

  // Authentication & RBAC
  static String authRegister(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/register';
  static String authLogin(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/login';
  static String authMe(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/me';
  static String authRefresh(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/refresh';
  static String authLogout(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/logout';
  static String authUsers(String baseUrl) => '$baseUrl${ApiConstants.authPrefix}/users';
  static String authUserRole(String baseUrl, String userId) =>
      '$baseUrl${ApiConstants.authPrefix}/users/$userId/role';
  static String authUserStatus(String baseUrl, String userId) =>
      '$baseUrl${ApiConstants.authPrefix}/users/$userId/status';

  // Mapping (Nishant)
  static String buildings(String baseUrl) => '$baseUrl${ApiConstants.mappingPrefix}/buildings';
  static String building(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId';
  static String floors(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors';
  static String floor(String baseUrl, String buildingId, String floorId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId';
  static String buildingGraph(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/graph';
  static String floorGraph(String baseUrl, String buildingId, String floorId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId/graph';
  static String nodes(String baseUrl, String buildingId, String floorId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId/nodes';
  static String node(String baseUrl, String buildingId, String floorId, String nodeId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId/nodes/$nodeId';
  static String edges(String baseUrl, String buildingId, String floorId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId/edges';
  static String edge(String baseUrl, String buildingId, String floorId, String edgeId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/floors/$floorId/edges/$edgeId';
  static String publishBuilding(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/publish';
  static String unpublishBuilding(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/unpublish';
  static String generateBuildingQr(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/qr';
  static String revokeBuildingQr(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.mappingPrefix}/buildings/$buildingId/qr';
  static String publicMap(String baseUrl, String publicMapId) =>
      '$baseUrl/api/v1/public/maps/$publicMapId';

  // Navigation (Pratik)
  static String computeRoute(String baseUrl) => '$baseUrl${ApiConstants.navigationPrefix}/route';

  // AI & Semantic (Surabhi)
  static String aiQuery(String baseUrl) => '$baseUrl${ApiConstants.aiPrefix}/query';
  static String aiStatus(String baseUrl) => '$baseUrl${ApiConstants.aiPrefix}/status';

  // Versioning (Piyush)
  static String versionSnapshots(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/snapshots';
  static String versionHistory(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/history';
  static String versionCompare(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/compare';
  static String versionRollback(String baseUrl, String buildingId) =>
      '$baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/rollback';
  static String versionDelete(
    String baseUrl,
    String buildingId,
    String versionId,
  ) =>
      '$baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/versions/$versionId';
}
