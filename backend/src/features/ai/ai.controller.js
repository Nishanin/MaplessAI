const { validateContract } = require('../../utils/schema_validator');
const db = require('../../config/database');
const mappingRepo = require('../mapping/mapping.repository');
const slmProviderModule = require('./slm_provider');
const semanticGraphService = require('./semantic_graph.service');
const graphQueryGeneratorService = require('./graph_query_generator.service');
const navigationRequestService = require('./navigation_request.service');

const SemanticGraphServiceClass = semanticGraphService.constructor;

/**
 * AI & Semantic Knowledge Graph Controller (Owner: Surabhi)
 * Converts natural-language user requests into validated structured graph queries.
 *
 * Architecture:
 *   HTTP Request
 *   → Schema Validation (ai-query)
 *   → SLM Provider abstraction (intent / entity / constraint generation)
 *   → Provider Output Validation & Sanitization (strict whitelist enforcement)
 *   → Graph Query Generation (controlled read-only query descriptor)
 *   → Confidence & Ambiguity Gate
 *   → Semantic Graph Service (deterministic candidate resolution)
 *   → NavigationRequest Construction (validated semantic-to-spatial handoff)
 *   → Schema Validation (ai-response)
 *   → HTTP Response
 *
 * CRITICAL SECURITY INVARIANTS:
 * 1. This controller NEVER executes arbitrary SQL or raw database mutations.
 * 2. It coordinates extraction and graph resolution without hardcoded destination IDs.
 * 3. targetNodeId is generated EXCLUSIVELY by the SemanticGraphService, never the provider.
 * 4. NavigationRequest is produced ONLY for resolved navigation intents, NEVER for lookups/fallback.
 * 5. All outgoing responses are strictly validated against contracts/ai-response.schema.json.
 */

const CONFIDENCE_THRESHOLD = 0.5;

/**
 * Builds a schema-valid FALLBACK payload.
 *
 * @param {string} [customMessage]
 * @param {number} [customConfidence]
 * @param {object} [constraints]
 * @returns {object}
 */
function buildFallbackPayload(customMessage, customConfidence = 0.0, constraints = {}) {
  return {
    intent: 'FALLBACK',
    entities: [],
    constraints: constraints && typeof constraints === 'object' ? constraints : {},
    targetNodeId: null,
    confidence: customConfidence,
    responseMessage:
      customMessage ||
      'I could not understand that request. Please rephrase — ' +
      'you can ask me to find rooms, labs, elevators, or emergency exits.',
    navigationRequest: null
  };
}

class AiController {
  async getStatus(req, res, next) {
    try {
      const probe = req.query?.probe === 'true';
      const status = await slmProviderModule.getProviderStatus({ probe });
      return res.status(200).json(status);
    } catch (error) {
      next(error);
    }
  }

  async processQuery(req, res, next) {
    try {
      // ── 1. Input validation ─────────────────────────────────────────────
      if (req.body && req.body.text !== undefined && typeof req.body.text !== 'string') {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid AiQuery schema: text must be a string'
          }
        });
      }

      const inputValidation = validateContract('ai-query', req.body);
      if (!inputValidation.valid) {
        return res.status(400).json({
          error: {
            code: 'VALIDATION_FAILED',
            message: 'Invalid AiQuery schema',
            details: inputValidation.errors
          }
        });
      }

      const { text, buildingId, userContext } = req.body;

      // ── 1b. Maximum query length defense ────────────────────────────────
      if (typeof text === 'string' && text.length > 1000) {
        return res.status(400).json({
          error: {
            code: 'QUERY_TOO_LONG',
            message: 'Query text exceeds maximum allowed length of 1000 characters.'
          }
        });
      }

      // ── 1c. Resolve building/floor graph context when DB is active ─────
      let activeGraphService = semanticGraphService;
      if (buildingId && buildingId !== 'vit-ce' && db.pool && !db.pool.ended) {
        const pgGraph = await mappingRepo.getBuildingGraph(buildingId, req.user || null);
        const requestedFloorId = userContext && typeof userContext.currentFloorId === 'string'
          ? userContext.currentFloorId.trim()
          : '';
        if (requestedFloorId) {
          const matchedFloor = pgGraph.floors.find((f) => f.id === requestedFloorId);
          if (!matchedFloor) {
            return res.status(404).json({
              error: {
                code: 'FLOOR_NOT_FOUND',
                message: `Floor '${requestedFloorId}' does not belong to building '${buildingId}'.`
              }
            });
          }
          const floorNodes = pgGraph.nodes.filter((n) => n.floorId === requestedFloorId);
          const floorNodeIds = new Set(floorNodes.map((n) => n.id));
          const floorEdges = pgGraph.edges.filter(
            (e) => floorNodeIds.has(e.startNodeId) && floorNodeIds.has(e.endNodeId)
          );
          activeGraphService = new SemanticGraphServiceClass({
            building: pgGraph.building,
            floor: matchedFloor,
            floors: [matchedFloor],
            nodes: floorNodes,
            edges: floorEdges,
            semanticMetadata: pgGraph.semanticMetadata
          });
        } else {
          activeGraphService = new SemanticGraphServiceClass(pgGraph);
        }
      }

      // ── 2. Query extraction via SLM Provider (with error isolation) ─────
      let provider;
      let rawExtraction;
      try {
        provider = slmProviderModule.getSlmProvider();
        rawExtraction = await provider.generateStructuredQuery({
          text,
          userContext,
          graphService: activeGraphService
        });
      } catch (providerErr) {
        const fallback = buildFallbackPayload('AI extraction service temporarily unavailable.', 0.0);
        return res.status(200).json(fallback);
      }

      if (provider && provider.isLiveProvider && provider.lastError) {
        return res.status(provider.lastError.statusCode || 503).json({
          error: {
            code: provider.lastError.code || 'AI_PROVIDER_UNAVAILABLE',
            message: provider.lastError.message || 'Configured AI provider is unavailable.',
            provider: provider.providerName || 'live'
          }
        });
      }

      // ── 3. Strict Provider Output Validation ────────────────────────────
      const validationResult = slmProviderModule.validateProviderOutput(rawExtraction);
      if (!validationResult.valid) {
        // Malformed provider output is safely handled via fallback
        const fallback = buildFallbackPayload('Provider extraction output was malformed.', 0.0);
        return res.status(200).json(fallback);
      }

      const extracted = validationResult.normalized;
      let { intent, entities, constraints, confidence, ambiguity } = extracted;
      let targetNodeId = null;
      let responseMessage = null;

      // ── 4. Structured Graph Query Generation ────────────────────────────
      let graphQuery;
      try {
        graphQuery = graphQueryGeneratorService.generateGraphQuery(extracted);
      } catch (genErr) {
        const fallback = buildFallbackPayload('Invalid or unsupported graph query generated.', 0.0);
        return res.status(200).json(fallback);
      }

      // ── 5. Confidence, Ambiguity & Operation Gate ───────────────────────
      if (
        graphQuery.operation === 'NO_OP' ||
        graphQuery.confidence < CONFIDENCE_THRESHOLD ||
        graphQuery.ambiguity
      ) {
        let fallbackMsg;
        if (graphQuery.ambiguity) {
          fallbackMsg = 'Your request is ambiguous or conflicting. Please specify a single room, lab, elevator, or emergency exit.';
        }
        const fallback = buildFallbackPayload(fallbackMsg, Math.min(graphQuery.confidence, CONFIDENCE_THRESHOLD), graphQuery.filters);
        const fallbackValidation = validateContract('ai-response', fallback);
        if (!fallbackValidation.valid) {
          return res.status(500).json({
            error: {
              code: 'AI_RESPONSE_VALIDATION_FAILED',
              message: 'Internal error: fallback response failed schema validation.',
              details: fallbackValidation.errors
            }
          });
        }
        return res.status(200).json(fallback);
      }

      // ── 6. Semantic Graph Candidate Resolution (with error isolation) ───
      let navigationRequest = null;

      if (Object.keys(graphQuery.filters).length > 0) {
        let resolution;
        try {
          resolution = activeGraphService.resolveCandidates(graphQuery.filters);
        } catch (graphErr) {
          const fallback = buildFallbackPayload('Semantic graph candidate resolution failed.', 0.0);
          return res.status(200).json(fallback);
        }

        if (resolution.status === 'resolved') {
          // Exactly one match found
          targetNodeId = resolution.candidateIds[0];
          const candidate = resolution.candidates[0];

          // Confidence monotonicity: downstream confidence never exceeds graphQuery or extracted confidence
          confidence = Math.min(graphQuery.confidence, extracted.confidence);

          // ── 7. NavigationRequest Construction (semantic-to-spatial handoff)
          // NavigationRequest is produced ONLY for resolved navigation intents (NAVIGATE_TO, FIND_NEAREST, EMERGENCY_EXIT).
          // Lookups (LOCATE_ROOM, QUERY_INFO) and ambiguous/fallback queries NEVER produce a NavigationRequest.
          if (navigationRequestService.NAVIGATION_INTENTS.includes(intent)) {
            try {
              navigationRequest = navigationRequestService.buildNavigationRequest({
                graphQuery,
                resolution,
                buildingId,
                userContext,
                intent
              });
            } catch (navErr) {
              navigationRequest = null;
            }
          }

          if (intent === 'EMERGENCY_EXIT') {
            responseMessage = `Emergency exit located (${candidate.name}). Please follow the highlighted route.`;
          } else if (intent === 'FIND_NEAREST') {
            responseMessage = `Nearest ${candidate.category} located (${candidate.name}). Please confirm your current location.`;
          } else if (intent === 'NAVIGATE_TO') {
            responseMessage = `Destination found: ${candidate.name}. Confirm your route on the map.`;
          } else if (intent === 'LOCATE_ROOM') {
            responseMessage = `Located ${candidate.name} on ${candidate.floorName || 'Floor 1'}.`;
          } else if (intent === 'QUERY_INFO') {
            responseMessage = `Facility info for ${candidate.name}: ${candidate.description || 'Information available on map.'}`;
          } else {
            responseMessage = `Found ${candidate.name}.`;
          }
        } else if (resolution.status === 'ambiguous') {
          // Multiple matches: safe ambiguity fallback
          intent = 'FALLBACK';
          targetNodeId = null;
          // Confidence monotonicity: ambiguous resolution cannot exceed 0.5 or graphQuery confidence
          confidence = Math.min(graphQuery.confidence, 0.50);
          navigationRequest = null;
          const candidateNames = resolution.candidates.map(c => c.name).join(', ');
          responseMessage = `Multiple matching locations found (${candidateNames}). Please specify which one you are looking for.`;
        } else {
          // Zero matches: safe not_found fallback
          intent = 'FALLBACK';
          targetNodeId = null;
          confidence = 0.0;
          navigationRequest = null;
          responseMessage = 'No matching location found for the specified criteria. Please rephrase or check the building map.';
        }
      } else {
        // Intent recognized but no specific constraints derived
        if (intent === 'NAVIGATE_TO') {
          responseMessage = 'Navigation requested. Please confirm your destination from the map.';
        } else if (intent === 'LOCATE_ROOM') {
          responseMessage = 'Searching for the location. Please provide more detail if possible.';
        } else if (intent === 'QUERY_INFO') {
          responseMessage = 'Looking up facility information. Please specify a room or area name.';
        }
      }

      // ── 8. Assemble response payload ────────────────────────────────────
      const responsePayload = {
        intent,
        entities,
        constraints,
        targetNodeId,
        confidence,
        responseMessage,
        navigationRequest: navigationRequest || null
      };

      // ── 9. Output validation ────────────────────────────────────────────
      const outputValidation = validateContract('ai-response', responsePayload);
      if (!outputValidation.valid) {
        return res.status(500).json({
          error: {
            code: 'AI_RESPONSE_VALIDATION_FAILED',
            message: 'Internal error: assembled AI response failed schema validation.',
            details: outputValidation.errors
          }
        });
      }

      return res.status(200).json(responsePayload);
    } catch (error) {
      next(error);
    }
  }
}

module.exports = new AiController();
