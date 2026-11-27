import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PLUGIN_ROOT = join(__dirname, '..');
const STATE_DIR = join(PLUGIN_ROOT, '.state');

function ensureStateDir() {
  if (!existsSync(STATE_DIR)) {
    mkdirSync(STATE_DIR, { recursive: true });
  }
}

function safeConvId(id) {
  return String(id || 'unknown').replace(/[^a-zA-Z0-9_-]/g, '_');
}

function statePathFor(convId) {
  return join(STATE_DIR, `conv-${safeConvId(convId)}.json`);
}

function readState(convId) {
  const p = statePathFor(convId);
  try {
    return JSON.parse(readFileSync(p, 'utf-8'));
  } catch {
    return {
      conversationId: convId,
      status: 'idle',
      startedAt: null,
      invocationNum: 0,
      modelName: '',
      transcriptPath: '',
      turnId: 0,
      turnStartedAt: null,
      lastUserInput: '',
      steps: {},
      updatedAt: Date.now(),
    };
  }
}

function writeStateAtomic(convId, state) {
  ensureStateDir();
  const p = statePathFor(convId);
  const tmp = `${p}.${process.pid}.tmp`;
  state.updatedAt = Date.now();
  writeFileSync(tmp, JSON.stringify(state), 'utf-8');
  renameSync(tmp, p);
}

function markExplicitUserConversation(convId, ts) {
  try {
    ensureStateDir();
    const ptr = join(STATE_DIR, 'user-prompt-conv.json');
    const ptrTmp = `${ptr}.${process.pid}.tmp`;
    writeFileSync(ptrTmp, JSON.stringify({ conversationId: convId, updatedAt: ts }), 'utf-8');
    renameSync(ptrTmp, ptr);
  } catch {}
}

function readHudConfig() {
  try {
    return JSON.parse(readFileSync(join(STATE_DIR, 'hud-config.json'), 'utf-8'));
  } catch {
    return { hudEnabled: true, chatSummaryEnabled: true };
  }
}

function readTranscriptSteps(transcriptPath) {
  if (!transcriptPath || !existsSync(transcriptPath)) return [];
  try {
    const raw = readFileSync(transcriptPath, 'utf-8');
    const lines = raw.split('\n');
    const steps = [];
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      try {
        steps.push(JSON.parse(trimmed));
      } catch {
        // Ignore partial line while flushing.
      }
    }
    return steps;
  } catch {
    return [];
  }
}

function parseIsoMs(iso) {
  if (typeof iso !== 'string' || !iso) return NaN;
  const ms = Date.parse(iso);
  return Number.isFinite(ms) ? ms : NaN;
}

function formatModelName(raw) {
  if (!raw || typeof raw !== 'string') return 'Gemini';
  const cleaned = raw.trim();
  const parts = cleaned.split('-');
  if (parts[0]?.toLowerCase() === 'gemini') {
    const effortWords = new Set(['low', 'medium', 'high', 'xhigh', 'minimal', 'max']);
    const last = parts[parts.length - 1]?.toLowerCase();
    let effort = '';
    const main = [...parts];
    if (effortWords.has(last) && main.length > 2) {
      effort = main.pop();
    }
    const label = main
      .map((p) => (/^\d+(\.\d+)?$/.test(p) ? p : p.charAt(0).toUpperCase() + p.slice(1)))
      .join(' ');
    if (effort) {
      const eLabel = effort === 'xhigh' ? 'XHigh' : effort.charAt(0).toUpperCase() + effort.slice(1);
      return `${label} (${eLabel})`;
    }
    return label;
  }
  return cleaned;
}

function fmtTokens(n) {
  const num = Number(n) || 0;
  if (num >= 1_000_000) return `${(num / 1_000_000).toFixed(2)}M`;
  if (num >= 10_000) return `${(num / 1_000).toFixed(1)}k`;
  if (num >= 1_000) return `${(num / 1_000).toFixed(2)}k`;
  return String(Math.round(num));
}

function fmtSpeed(tps) {
  if (!Number.isFinite(tps) || tps <= 0) return '—';
  return tps >= 100 ? `${Math.round(tps)}` : `${tps.toFixed(1)}`;
}

function fmtDuration(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return '0.0s';
  const sec = ms / 1000;
  if (sec < 60) return `${sec.toFixed(1)}s`;
  const m = Math.floor(sec / 60);
  const s = (sec % 60).toFixed(0).padStart(2, '0');
  return `${m}m${s}s`;
}

async function readStdinJson() {
  const chunks = [];
  for await (const chunk of process.stdin) {
    chunks.push(chunk);
  }
  const text = Buffer.concat(chunks).toString('utf-8').trim();
  if (!text) return {};
  return JSON.parse(text);
}

async function main() {
  let payload = {};
  try {
    payload = await readStdinJson();
  } catch {
    process.stdout.write('{}');
    return;
  }

  const event = payload.hookEventName || '';
  const convId = payload.conversationId || '';
  const transcriptPath = payload.transcriptPath || '';
  const now = Date.now();

  if (!convId) {
    process.stdout.write('{}');
    return;
  }

  const state = readState(convId);
  if (transcriptPath) state.transcriptPath = transcriptPath;
  if (payload.modelName && payload.modelName !== 'auto') {
    state.modelName = payload.modelName;
  }

  if (event === 'PreInvocation') {
    const invNum = typeof payload.invocationNum === 'number' ? payload.invocationNum : 0;
    const initSteps = typeof payload.initialNumSteps === 'number' ? payload.initialNumSteps : -1;
    const userInput = typeof payload.lastUserInput === 'string' ? payload.lastUserInput : '';
    const isNewTurn =
      (userInput && userInput !== state.lastUserInput) ||
      (initSteps >= 0 && state.turnInitialSteps !== initSteps && invNum <= 0);
    if (isNewTurn || !state.turnId) {
      state.turnId = (Number(state.turnId) || 0) + 1;
      state.turnStartedAt = now;
      state.turnInitialSteps = initSteps;
      state.lastToolName = '';
      state.turnToolCount = 0;
      if (userInput) state.lastUserInput = userInput;

      // Only mark as UI-focused conversation if triggered by an explicit human prompt (never background continuations or subagents).
      if (invNum <= 0 && state.transcriptPath) {
        const recent = readTranscriptSteps(state.transcriptPath);
        const lastEntry = recent[recent.length - 1];
        if (lastEntry?.type === 'USER_INPUT' && lastEntry?.source === 'USER_EXPLICIT') {
          markExplicitUserConversation(convId, now);
        }
      }
    }
    state.status = 'running';
    state.phase = 'model';
    state.startedAt = now;
    state.invocationNum = invNum;
    writeStateAtomic(convId, state);
    process.stdout.write('{}');
    return;
  }

  if (event === 'PostToolUse') {
    const toolName = payload.toolCall?.name || '';
    if (toolName) {
      state.lastToolName = toolName;
      state.lastToolAt = now;
      state.turnToolCount = (Number(state.turnToolCount) || 0) + 1;
    }
    state.status = 'running';
    state.phase = 'tool';
    writeStateAtomic(convId, state);
    process.stdout.write('{}');
    return;
  }

  if (event === 'PostInvocation') {
    const steps = readTranscriptSteps(state.transcriptPath);
    let latestPlannerIdx = -1;
    for (let i = steps.length - 1; i >= 0; i--) {
      if (steps[i]?.type === 'PLANNER_RESPONSE') {
        latestPlannerIdx = i;
        break;
      }
    }

    let recordedStep = null;
    if (latestPlannerIdx >= 0) {
      const planner = steps[latestPlannerIdx];
      const stepIndex = planner.step_index;
      const outTok = Number(planner.output_tokens) || 0;
      const inTok = Number(planner.input_tokens) || 0;
      const cacheTok = Number(planner.cache_read_tokens) || 0;
      const toolCalls = Array.isArray(planner.tool_calls) ? planner.tool_calls : [];
      const hasToolCalls = toolCalls.length > 0;
      const model = planner.model || state.modelName || 'gemini';

      // Determine pure LLM generation duration:
      // - No tool calls (final response): exact ms from PreInvocation -> PostInvocation.
      // - With tool calls: use first tool step's created_at minus start so tool runtime is excluded.
      let durationMs = null;
      const startedAt = Number(state.startedAt) || NaN;
      const plannerCreatedMs = parseIsoMs(planner.created_at);

      if (!hasToolCalls && Number.isFinite(startedAt) && now > startedAt) {
        durationMs = now - startedAt;
      } else if (hasToolCalls) {
        // Scan all tool steps emitted by this PLANNER_RESPONSE: Antigravity stamps each tool step's created_at
        // as its JSON arrives in the LLM stream, so the LAST tool step's created_at is the true end-of-stream!
        let maxToolCreatedMs = NaN;
        for (let k = latestPlannerIdx + 1; k < steps.length; k++) {
          const st = steps[k];
          if (!st || st.type === 'USER_INPUT' || st.type === 'PLANNER_RESPONSE') break;
          if (st.type === 'SYSTEM_MESSAGE') continue;
          const cms = parseIsoMs(st.created_at);
          if (Number.isFinite(cms) && (!Number.isFinite(maxToolCreatedMs) || cms > maxToolCreatedMs)) {
            maxToolCreatedMs = cms;
          }
        }
        if (Number.isFinite(maxToolCreatedMs) && Number.isFinite(startedAt)) {
          // maxToolCreatedMs is second-resolution UTC; align startedAt to avoid negative sub-second skew.
          const rawDiff = maxToolCreatedMs - startedAt;
          if (rawDiff >= 300) {
            durationMs = rawDiff;
          } else if (Number.isFinite(plannerCreatedMs) && maxToolCreatedMs > plannerCreatedMs) {
            durationMs = maxToolCreatedMs - plannerCreatedMs;
          } else {
            durationMs = Math.max(500, now - startedAt);
          }
        } else if (Number.isFinite(maxToolCreatedMs) && Number.isFinite(plannerCreatedMs) && maxToolCreatedMs > plannerCreatedMs) {
          durationMs = maxToolCreatedMs - plannerCreatedMs;
        } else if (Number.isFinite(startedAt) && now > startedAt) {
          durationMs = now - startedAt;
        }
      }

      if (!Number.isFinite(durationMs) || durationMs <= 0) {
        // Fallback when second-level timestamps collide: estimate conservative duration.
        durationMs = Math.max(800, Math.round((outTok / 120) * 1000));
      } else if (hasToolCalls && durationMs < 800 && outTok > 150) {
        durationMs = Math.max(durationMs, Math.round((outTok / 150) * 1000));
      }

      const tokPerSec = outTok > 0 ? outTok / (durationMs / 1000) : 0;

      if (stepIndex !== undefined && stepIndex !== null) {
        recordedStep = {
          step_index: stepIndex,
          turn_id: state.turnId || 1,
          invocation_num: Number(payload.invocationNum) || state.invocationNum || 1,
          model,
          input_tokens: inTok,
          cache_read_tokens: cacheTok,
          output_tokens: outTok,
          duration_ms: Math.round(durationMs),
          tok_per_sec: Number(tokPerSec.toFixed(2)),
          has_tool_calls: hasToolCalls,
          tool_count: toolCalls.length,
          exact: true,
          timestamp: now,
        };
        state.steps[String(stepIndex)] = recordedStep;
        state.modelName = model;

        // Bound state file size on very long conversations (transcript.jsonl retains full history).
        const keys = Object.keys(state.steps);
        if (keys.length > 360) {
          keys
            .sort((a, b) => Number(a) - Number(b))
            .slice(0, keys.length - 300)
            .forEach((k) => {
              delete state.steps[k];
            });
        }
      }
    }

    // If this invocation ended with a final response (no tool calls), mark idle and emit inline summary.
    if (recordedStep && !recordedStep.has_tool_calls) {
      state.status = 'idle';
      state.startedAt = null;
      writeStateAtomic(convId, state);

      // Collect ONLY steps belonging to the current user turn (after the last USER_INPUT in transcript).
      let lastUserPos = -1;
      for (let i = steps.length - 1; i >= 0; i--) {
        if (steps[i]?.type === 'USER_INPUT') {
          lastUserPos = i;
          break;
        }
      }
      const turnSteps = [];
      for (let i = lastUserPos + 1; i < steps.length; i++) {
        if (steps[i]?.type !== 'PLANNER_RESPONSE') continue;
        const idx = steps[i].step_index;
        const saved = state.steps[String(idx)];
        if (saved) {
          turnSteps.push(saved);
        } else {
          turnSteps.push({
            step_index: idx,
            output_tokens: Number(steps[i].output_tokens) || 0,
            input_tokens: Number(steps[i].input_tokens) || 0,
            cache_read_tokens: Number(steps[i].cache_read_tokens) || 0,
            duration_ms: 0,
          });
        }
      }
      if (turnSteps.length === 0) {
        turnSteps.push(recordedStep);
      }

      const totalOut = turnSteps.reduce((acc, s) => acc + (s.output_tokens || 0), 0);
      const totalIn = turnSteps.reduce((acc, s) => acc + (s.input_tokens || 0), 0);
      const totalCache = turnSteps.reduce((acc, s) => acc + (s.cache_read_tokens || 0), 0);
      const totalDurMs = turnSteps.reduce((acc, s) => acc + (s.duration_ms || 0), 0);
      const avgTps = totalDurMs > 0 ? totalOut / (totalDurMs / 1000) : recordedStep.tok_per_sec;
      const denomIn = totalIn + totalCache;
      const cachePct = denomIn > 0 ? Math.round((totalCache / denomIn) * 100) : 0;
      const modelLabel = formatModelName(recordedStep.model);

      let summaryLine = '';
      if (turnSteps.length <= 1) {
        summaryLine = `⚡ ${fmtSpeed(recordedStep.tok_per_sec)} tok/s · 输出 ${fmtTokens(recordedStep.output_tokens)} · 输入 ${fmtTokens(totalIn + totalCache)}（缓存 ${cachePct}%）· 耗时 ${fmtDuration(recordedStep.duration_ms)} · ${modelLabel}`;
      } else {
        summaryLine = `⚡ 本轮 ${fmtSpeed(avgTps)} tok/s（末步 ${fmtSpeed(recordedStep.tok_per_sec)} tok/s）· ${turnSteps.length} 步 · 输出 ${fmtTokens(totalOut)} · 输入 ${fmtTokens(totalIn + totalCache)}（缓存 ${cachePct}%）· 纯模型耗时 ${fmtDuration(totalDurMs)} · ${modelLabel}`;
      }

      const hudCfg = readHudConfig();
      if (hudCfg.chatSummaryEnabled === false) {
        process.stdout.write('{}');
        return;
      }

      const outPayload = {
        injectSteps: [
          {
            systemMessage: {
              systemMessage: summaryLine,
            },
          },
        ],
      };
      process.stdout.write(JSON.stringify(outPayload));
      return;
    }

    // Tool-calling step finished; keep state updated for the sidecar.
    state.status = 'running';
    writeStateAtomic(convId, state);
    process.stdout.write('{}');
    return;
  }

  if (event === 'Stop') {
    state.status = 'idle';
    state.phase = 'idle';
    state.startedAt = null;
    writeStateAtomic(convId, state);
    process.stdout.write('{}');
    return;
  }

  process.stdout.write('{}');
}

main().catch(() => {
  process.stdout.write('{}');
});
