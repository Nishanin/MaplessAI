const { Router } = require('express');
const controller = require('./mapping.controller');
const {
  authenticateToken,
  optionalAuthenticateToken,
  authorizeRoles,
  authorizeBuildingOwnerOrAdmin
} = require('../auth/auth.middleware');

const router = Router();
const requireCreatorOrAdmin = [authenticateToken, authorizeRoles('creator', 'admin')];
const requireBuildingOwnerOrAdmin = [
  authenticateToken,
  authorizeRoles('creator', 'admin'),
  authorizeBuildingOwnerOrAdmin('buildingId')
];

// Mapping routes (Owner: Nishant)
// Buildings CRUD
router.get('/buildings', optionalAuthenticateToken, controller.getBuildings);
router.post('/buildings', ...requireCreatorOrAdmin, controller.createBuilding);
router.put('/buildings/:buildingId', ...requireBuildingOwnerOrAdmin, controller.updateBuilding);
router.delete('/buildings/:buildingId', ...requireBuildingOwnerOrAdmin, controller.deleteBuilding);

// Floors CRUD
router.get('/buildings/:buildingId/floors', optionalAuthenticateToken, controller.getFloors);
router.post('/buildings/:buildingId/floors', ...requireBuildingOwnerOrAdmin, controller.createFloor);
router.put('/buildings/:buildingId/floors/:floorId', ...requireBuildingOwnerOrAdmin, controller.updateFloor);
router.delete('/buildings/:buildingId/floors/:floorId', ...requireBuildingOwnerOrAdmin, controller.deleteFloor);

// Complete building & floor graph retrieval
router.get('/buildings/:buildingId/graph', optionalAuthenticateToken, controller.getBuildingGraph);
router.get('/buildings/:buildingId/floors/:floorId/graph', optionalAuthenticateToken, controller.getFloorGraph);

// Nodes CRUD
router.post('/buildings/:buildingId/floors/:floorId/nodes', ...requireBuildingOwnerOrAdmin, controller.createNode);
router.put('/buildings/:buildingId/floors/:floorId/nodes/:nodeId', ...requireBuildingOwnerOrAdmin, controller.updateNode);
router.delete('/buildings/:buildingId/floors/:floorId/nodes/:nodeId', ...requireBuildingOwnerOrAdmin, controller.deleteNode);

// Edges CRUD
router.post('/buildings/:buildingId/floors/:floorId/edges', ...requireBuildingOwnerOrAdmin, controller.createEdge);
router.put('/buildings/:buildingId/floors/:floorId/edges/:edgeId', ...requireBuildingOwnerOrAdmin, controller.updateEdge);
router.delete('/buildings/:buildingId/floors/:floorId/edges/:edgeId', ...requireBuildingOwnerOrAdmin, controller.deleteEdge);

// Transactional map publication & lifecycle
router.post('/buildings/:buildingId/publish', ...requireBuildingOwnerOrAdmin, controller.publishBuildingMap);
router.post('/buildings/:buildingId/unpublish', ...requireBuildingOwnerOrAdmin, controller.unpublishBuilding);

// Creator QR Sharing
router.post('/buildings/:buildingId/qr', ...requireBuildingOwnerOrAdmin, controller.generateQr);
router.delete('/buildings/:buildingId/qr', ...requireBuildingOwnerOrAdmin, controller.revokeQr);

module.exports = router;
