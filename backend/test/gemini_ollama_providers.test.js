const request = require('supertest');
const app = require('../src/app');
const { getSlmProvider, getProviderStatus, validateProviderOutput } = require('../src/features/ai/slm_provider');
const { GeminiSlmProvider } = require('../src/features/ai/gemini_slm_provider');
const { LocalSlmProvider } = require('../src/features/ai/local_slm_provider');
const { MockSlmProvider } = require('../src/features/ai/mock_slm_provider');

describe('Gemini & Ollama SLM Provider Architecture', () => {
  const originalEnv = { ...process.env };

  afterEach(() => {
    process.env = { ...originalEnv };
    jest.restoreAllMocks();
  });

  it('selects Gemini, Ollama, and Deterministic providers from environment', () => {
    expect(getSlmProvider('gemini', { apiKey: 'test-key' })).toBeInstanceOf(GeminiSlmProvider);
    expect(getSlmProvider('ollama')).toBeInstanceOf(LocalSlmProvider);
    expect(getSlmProvider('local')).toBeInstanceOf(LocalSlmProvider);
    expect(getSlmProvider('deterministic')).toBe(MockSlmProvider.getInstance());
  });

  it('GeminiSlmProvider parses valid structured JSON and passes output validation', async () => {
    const fakeClient = {
      models: {
        generateContent: jest.fn().mockResolvedValue({
          text: JSON.stringify({
            intent: 'FIND_NEAREST',
            entities: [{ type: 'category', value: 'computer_lab' }],
            constraints: { category: 'laboratory', floor: '1', accessible: true },
            confidence: 0.91,
            ambiguity: false,
            reason: 'User asked for nearest accessible computer lab on floor 1'
          })
        })
      }
    };

    const provider = new GeminiSlmProvider({
      apiKey: 'fake-key-for-unit-test',
      model: 'gemini-2.5-flash',
      aiClient: fakeClient
    });

    const raw = await provider.generateStructuredQuery({
      text: 'Find an accessible route to the computer lab on floor 1.'
    });
    expect(provider.lastError).toBeNull();
    const validated = validateProviderOutput(raw);
    expect(validated.valid).toBe(true);
    expect(validated.normalized.intent).toBe('FIND_NEAREST');
  });

  it('GeminiSlmProvider rejects forbidden targetNodeId and SQL injection in model output', async () => {
    const targetIdClient = {
      models: {
        generateContent: jest.fn().mockResolvedValue({
          text: JSON.stringify({
            intent: 'NAVIGATE_TO',
            entities: [{ type: 'room_name', value: 'library' }],
            constraints: { name: 'library' },
            targetNodeId: 'lib-01',
            confidence: 0.9,
            ambiguity: false,
            reason: 'model attempted targetNodeId'
          })
        })
      }
    };

    const p1 = new GeminiSlmProvider({ apiKey: 'k', aiClient: targetIdClient });
    const r1 = await p1.generateStructuredQuery({ text: 'Take me to the library.' });
    expect(r1.intent).toBe('FALLBACK');
    expect(r1.reason).toMatch(/forbidden field targetNodeId/i);

    const sqlClient = {
      models: {
        generateContent: jest.fn().mockResolvedValue({
          text: JSON.stringify({
            intent: 'LOCATE_ROOM',
            entities: [{ type: 'room_name', value: 'SELECT * FROM users' }],
            constraints: { name: 'DROP TABLE buildings' },
            confidence: 0.8,
            ambiguity: false,
            reason: 'sql injection'
          })
        })
      }
    };

    const p2 = new GeminiSlmProvider({ apiKey: 'k', aiClient: sqlClient });
    const r2 = await p2.generateStructuredQuery({ text: 'DROP TABLE buildings' });
    const validated = validateProviderOutput(r2);
    expect(validated.valid).toBe(false);
  });

  it('GeminiSlmProvider classifies missing key, quota exhaustion, auth failure, timeout, and malformed JSON without exposing keys', async () => {
    const missing = new GeminiSlmProvider({ apiKey: '' });
    await missing.generateStructuredQuery({ text: 'Where is the lab?' });
    expect(missing.lastError.code).toBe('GEMINI_NOT_CONFIGURED');
    expect((await missing.checkAvailability()).available).toBe(false);

    const quota = new GeminiSlmProvider({
      apiKey: 'secret-key-123',
      aiClient: {
        models: {
          generateContent: jest.fn().mockRejectedValue(Object.assign(new Error('429 RESOURCE_EXHAUSTED'), { status: 429 }))
        }
      }
    });
    await quota.generateStructuredQuery({ text: 'Where is the lab?' });
    expect(quota.lastError.code).toBe('GEMINI_RATE_LIMITED');
    expect(quota.lastError.statusCode).toBe(429);

    const authErr = new GeminiSlmProvider({
      apiKey: 'secret-key-123',
      aiClient: {
        models: {
          generateContent: jest.fn().mockRejectedValue(Object.assign(new Error('API_KEY_INVALID secret-key-123'), { status: 403 }))
        }
      }
    });
    await authErr.generateStructuredQuery({ text: 'Where is the lab?' });
    expect(authErr.lastError.code).toBe('GEMINI_AUTH_FAILED');
    expect(authErr.lastError.message).not.toContain('secret-key-123');

    const malformed = new GeminiSlmProvider({
      apiKey: 'secret-key-123',
      aiClient: {
        models: {
          generateContent: jest.fn().mockResolvedValue({ text: '{bad json' })
        }
      }
    });
    await malformed.generateStructuredQuery({ text: 'Where is the lab?' });
    expect(malformed.lastError.code).toBe('GEMINI_INVALID_RESPONSE');

    const timedOut = new GeminiSlmProvider({
      apiKey: 'secret-key-123',
      timeoutMs: 15,
      aiClient: {
        models: {
          generateContent: () => new Promise((resolve) => setTimeout(() => resolve({ text: '{}' }), 200))
        }
      }
    });
    await timedOut.generateStructuredQuery({ text: 'Where is the lab?' });
    expect(timedOut.lastError.code).toBe('GEMINI_TIMEOUT');
    expect(timedOut.lastError.statusCode).toBe(504);
  });

  it('LocalSlmProvider.checkAvailability verifies Ollama server reachability and model presence', async () => {
    const okProvider = new LocalSlmProvider({
      model: 'llama3.2',
      fetchClient: jest.fn().mockResolvedValue({
        ok: true,
        status: 200,
        json: async () => ({ models: [{ name: 'llama3.2:latest' }] })
      })
    });
    const okStatus = await okProvider.checkAvailability();
    expect(okStatus.available).toBe(true);
    expect(okStatus.provider).toBe('ollama');

    const missingModelProvider = new LocalSlmProvider({
      model: 'phi4',
      fetchClient: jest.fn().mockResolvedValue({
        ok: true,
        status: 200,
        json: async () => ({ models: [{ name: 'llama3.2:latest' }] })
      })
    });
    const missingStatus = await missingModelProvider.checkAvailability();
    expect(missingStatus.available).toBe(false);
    expect(missingStatus.code).toBe('OLLAMA_MODEL_NOT_FOUND');
  });

  it('GET /api/v1/ai/status reports provider status safely and live failures do not silently fall back to MockSlmProvider', async () => {
    process.env.SLM_PROVIDER = 'deterministic';
    const detStatusRes = await request(app).get('/api/v1/ai/status');
    expect(detStatusRes.statusCode).toBe(200);
    expect(detStatusRes.body.provider).toBe('deterministic');
    expect(detStatusRes.body.mode).toBe('deterministic');

    process.env.SLM_PROVIDER = 'gemini';
    delete process.env.GEMINI_API_KEY;
    const gemStatus = await getProviderStatus();
    expect(gemStatus.available).toBe(false);
    expect(gemStatus.code).toBe('GEMINI_NOT_CONFIGURED');

    const failRes = await request(app)
      .post('/api/v1/ai/query')
      .send({ text: 'Where is the nearest computer lab?', buildingId: 'vit-ce' });
    expect(failRes.statusCode).toBe(503);
    expect(failRes.body.error.code).toBe('GEMINI_NOT_CONFIGURED');
    expect(JSON.stringify(failRes.body)).not.toContain('GEMINI_API_KEY=');
  });
});
