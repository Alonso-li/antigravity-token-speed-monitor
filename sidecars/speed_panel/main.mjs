import { execFileSync, spawn } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Response, SidecarApp } from 'sidecar_sdk';

const __dirname = dirname(fileURLToPath(import.meta.url));
const PLUGIN_ROOT = join(__dirname, '..', '..');
const STATE_DIR = join(PLUGIN_ROOT, '.state');
const HUD_SRC = join(PLUGIN_ROOT, 'hud', 'hud.m');
const HUD_APP_CONTENTS = join(PLUGIN_ROOT, 'bin', 'TokenSpeedHUD.app', 'Contents');
const HUD_PLIST = join(HUD_APP_CONTENTS, 'Info.plist');
const HUD_BIN = join(HUD_APP_CONTENTS, 'MacOS', 'token-speed-hud');
const HUD_WIN_SRC = join(PLUGIN_ROOT, 'hud', 'hud.cs');
const HUD_WIN_BIN = join(PLUGIN_ROOT, 'bin', 'token-speed-hud.exe');
const HUD_CONFIG_PATH = join(STATE_DIR, 'hud-config.json');

function ensureDir(dir) {
  if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
}

function readHudConfig() {
  try {
    const raw = JSON.parse(readFileSync(HUD_CONFIG_PATH, 'utf-8'));
    return {
      hudEnabled: raw.hudEnabled !== false,
      chatSummaryEnabled: raw.chatSummaryEnabled !== false,
      hideAxHint: raw.hideAxHint === true,
      themeMode: ['auto', 'light', 'dark'].includes(raw.themeMode) ? raw.themeMode : 'auto',
      hostTheme: ['light', 'dark'].includes(raw.hostTheme) ? raw.hostTheme : '',
      hudStyle: ['pro', 'standard', 'minimal'].includes(raw.hudStyle) ? raw.hudStyle : 'pro',
      surfaceStyle: raw.surfaceStyle === 'seamless' ? 'seamless' : 'card',
      sizeMode: ['small', 'medium', 'large'].includes(raw.sizeMode) ? raw.sizeMode : 'medium',
      anchorPreset: ['above_input', 'center', 'right', 'left'].includes(raw.anchorPreset) ? raw.anchorPreset : 'above_input',
      offsetX: Number(raw.offsetX) || 0,
      offsetY: Number(raw.offsetY) || 0,
      resetSeq: Number(raw.resetSeq) || 0,
      promptAxSeq: Number(raw.promptAxSeq) || 0,
    };
  } catch {
    return {
      hudEnabled: true,
      chatSummaryEnabled: true,
      hideAxHint: false,
      themeMode: 'auto',
      hostTheme: '',
      hudStyle: 'pro',
      surfaceStyle: 'card',
      sizeMode: 'medium',
      anchorPreset: 'above_input',
      offsetX: 0,
      offsetY: 0,
      resetSeq: 0,
      promptAxSeq: 0,
    };
  }
}

function writeHudConfig(patch) {
  ensureDir(STATE_DIR);
  const next = { ...readHudConfig(), ...patch };
  const tmp = `${HUD_CONFIG_PATH}.${process.pid}.tmp`;
  writeFileSync(tmp, JSON.stringify(next, null, 2), 'utf-8');
  renameSync(tmp, HUD_CONFIG_PATH);
  return next;
}

const STATIC = {
  '/styles.css': ['styles.css', 'text/css; charset=utf-8'],
  '/app.js': ['app.js', 'application/javascript; charset=utf-8'],
};

const ID_RE = /^[0-9a-f-]{8,}$/i;
const STALE_RUNNING_MS = 5 * 60 * 1000;

function findAppDataDirs() {
  const dirs = [];
  const seen = new Set();
  const add = (d) => {
    if (d && !seen.has(d) && existsSync(join(d, 'brain'))) {
      seen.add(d);
      dirs.push(d);
    }
  };

  const dataDir = process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR;
  if (dataDir) {
    for (let d = dataDir; d !== dirname(d); d = dirname(d)) {
      if (basename(d) === 'sidecar_data') {
        add(dirname(d));
        break;
      }
    }
  }

  const geminiRoot = join(homedir(), '.gemini');
  for (const name of ['antigravity', 'antigravity-ide', 'antigravity-cli']) {
    add(join(geminiRoot, name));
  }
  return dirs;
}

function safeConvId(id) {
  return String(id || 'unknown').replace(/[^a-zA-Z0-9_-]/g, '_');
}

function readHookState(convId) {
  if (!convId) return null;
  const p = join(STATE_DIR, `conv-${safeConvId(convId)}.json`);
  try {
    const st = statSync(p);
    const data = JSON.parse(readFileSync(p, 'utf-8'));
    return { data, mtimeMs: st.mtimeMs, size: st.size };
  } catch {
    return null;
  }
}

function findTranscriptPath(convId, hookState) {
  const fromHook = hookState?.data?.transcriptPath;
  if (fromHook && existsSync(fromHook)) return fromHook;

  for (const appData of findAppDataDirs()) {
    const candidate = join(appData, 'brain', convId, '.system_generated', 'logs', 'transcript.jsonl');
    if (existsSync(candidate)) return candidate;
  }
  return null;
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

function parseIsoMs(iso) {
  if (typeof iso !== 'string' || !iso) return NaN;
  const ms = Date.parse(iso);
  return Number.isFinite(ms) ? ms : NaN;
}

// Simple mtime-keyed cache for transcript parsing.
const transcriptCache = new Map();

function readTranscriptCached(path) {
  try {
    const st = statSync(path);
    const cached = transcriptCache.get(path);
    if (cached && cached.mtimeMs === st.mtimeMs && cached.size === st.size) {
      return cached;
    }
    const raw = readFileSync(path, 'utf-8');
    const lines = raw.split('\n');
    const entries = [];
    for (const line of lines) {
      const t = line.trim();
      if (!t) continue;
      try {
        entries.push(JSON.parse(t));
      } catch {
        // Ignore truncated last line while writing.
      }
    }
    const result = { entries, mtimeMs: st.mtimeMs, size: st.size };
    transcriptCache.set(path, result);
    return result;
  } catch {
    return null;
  }
}

function extractStepsForConversation(convId) {
  const hookWrap = readHookState(convId);
  const hookData = hookWrap?.data || null;
  const hookSteps = hookData?.steps || {};
  const transcriptPath = findTranscriptPath(convId, hookWrap);
  const transcriptWrap = transcriptPath ? readTranscriptCached(transcriptPath) : null;
  const entries = transcriptWrap?.entries || [];

  const merged = [];
  const seenIndices = new Set();
  let turnCounter = 0;

  for (let i = 0; i < entries.length; i++) {
    const e = entries[i];
    if (e?.type === 'USER_INPUT') {
      turnCounter += 1;
      continue;
    }
    if (e?.type !== 'PLANNER_RESPONSE') continue;

    const stepIndex = e.step_index;
    seenIndices.add(stepIndex);
    const h = hookSteps[String(stepIndex)] || null;

    const outTok = Number(e.output_tokens ?? h?.output_tokens) || 0;
    const inTok = Number(e.input_tokens ?? h?.input_tokens) || 0;
    const cacheTok = Number(e.cache_read_tokens ?? h?.cache_read_tokens) || 0;
    const model = e.model || h?.model || 'gemini';
    const toolCalls = Array.isArray(e.tool_calls) ? e.tool_calls : [];
    const hasToolCalls = h?.has_tool_calls ?? toolCalls.length > 0;
    const toolCount = h?.tool_count ?? toolCalls.length;
    const createdMs = parseIsoMs(e.created_at);

    let durationMs = null;
    let tokPerSec = null;
    let exact = false;

    // Scan all tool steps belonging to this PLANNER_RESPONSE: the last tool step's created_at marks end of LLM stream.
    let firstToolMs = NaN;
    let maxToolMs = NaN;
    if (hasToolCalls) {
      for (let k = i + 1; k < entries.length; k++) {
        const st = entries[k];
        if (!st || st.type === 'USER_INPUT' || st.type === 'PLANNER_RESPONSE') break;
        if (st.type === 'SYSTEM_MESSAGE') continue;
        const cms = parseIsoMs(st.created_at);
        if (Number.isFinite(cms)) {
          if (!Number.isFinite(firstToolMs) || cms < firstToolMs) firstToolMs = cms;
          if (!Number.isFinite(maxToolMs) || cms > maxToolMs) maxToolMs = cms;
        }
      }
    }
    const streamSpanMs =
      Number.isFinite(maxToolMs) && Number.isFinite(createdMs) && maxToolMs > createdMs && maxToolMs - createdMs <= 900_000
        ? maxToolMs - createdMs
        : NaN;

    if (h && Number.isFinite(h.duration_ms) && h.duration_ms > 0) {
      // Heal historical multi-tool steps where pre-fix hook stopped at the 1st streamed tool instead of the last tool.
      durationMs = Number.isFinite(streamSpanMs) && streamSpanMs > h.duration_ms + 1500 ? streamSpanMs : h.duration_ms;
      tokPerSec = outTok > 0 ? outTok / (durationMs / 1000) : 0;
      exact = true;
    } else if (hasToolCalls && Number.isFinite(streamSpanMs) && streamSpanMs > 0) {
      durationMs = streamSpanMs;
      tokPerSec = outTok > 0 ? outTok / (durationMs / 1000) : 0;
      exact = false;
    }

    merged.push({
      conversationId: convId,
      step_index: stepIndex,
      turn_id: h?.turn_id || Math.max(1, turnCounter),
      model,
      modelLabel: formatModelName(model),
      input_tokens: inTok,
      cache_read_tokens: cacheTok,
      output_tokens: outTok,
      duration_ms: durationMs,
      tok_per_sec: tokPerSec !== null ? Number(tokPerSec.toFixed(1)) : null,
      has_tool_calls: hasToolCalls,
      tool_count: toolCount,
      exact,
      timestamp: h?.timestamp || (Number.isFinite(createdMs) ? createdMs : Date.now()),
    });
  }

  // Include any hook-recorded step not yet flushed to transcript.
  for (const h of Object.values(hookSteps)) {
    if (!h || seenIndices.has(h.step_index)) continue;
    merged.push({
      conversationId: convId,
      step_index: h.step_index,
      turn_id: h.turn_id || 1,
      model: h.model || 'gemini',
      modelLabel: formatModelName(h.model || 'gemini'),
      input_tokens: h.input_tokens || 0,
      cache_read_tokens: h.cache_read_tokens || 0,
      output_tokens: h.output_tokens || 0,
      duration_ms: h.duration_ms || null,
      tok_per_sec: Number.isFinite(h.tok_per_sec) ? Number(h.tok_per_sec.toFixed(1)) : null,
      has_tool_calls: Boolean(h.has_tool_calls),
      tool_count: h.tool_count || 0,
      exact: true,
      timestamp: h.timestamp || Date.now(),
    });
  }

  merged.sort((a, b) => a.timestamp - b.timestamp || a.step_index - b.step_index);

  // Determine live running state.
  let live = { status: 'idle', startedAt: null, model: '', modelLabel: '', invocationNum: 0 };
  if (hookData) {
    const isRunning =
      hookData.status === 'running' &&
      Number.isFinite(hookData.startedAt) &&
      Date.now() - (hookData.updatedAt || hookData.startedAt) < STALE_RUNNING_MS;
    live = {
      status: isRunning ? 'running' : 'idle',
      startedAt: isRunning ? hookData.startedAt : null,
      model: hookData.modelName || merged[merged.length - 1]?.model || '',
      modelLabel: formatModelName(hookData.modelName || merged[merged.length - 1]?.model || 'gemini'),
      invocationNum: hookData.invocationNum || 0,
    };
  }

  const sig = `${convId}:${hookWrap?.mtimeMs || 0}:${hookWrap?.size || 0}:${transcriptWrap?.mtimeMs || 0}:${transcriptWrap?.size || 0}:${live.status}`;
  return { steps: merged, live, sig };
}

function listRecentConversations(limit = 20) {
  const found = [];
  for (const appData of findAppDataDirs()) {
    const brainDir = join(appData, 'brain');
    let entries;
    try {
      entries = readdirSync(brainDir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const ent of entries) {
      if (!ent.isDirectory() || !ID_RE.test(ent.name)) continue;
      const tPath = join(brainDir, ent.name, '.system_generated', 'logs', 'transcript.jsonl');
      try {
        const st = statSync(tPath);
        found.push({ convId: ent.name, mtimeMs: st.mtimeMs });
      } catch {
        // No transcript yet.
      }
    }
  }
  found.sort((a, b) => b.mtimeMs - a.mtimeMs);
  const unique = [];
  const seen = new Set();
  for (const item of found) {
    if (seen.has(item.convId)) continue;
    seen.add(item.convId);
    unique.push(item.convId);
    if (unique.length >= limit) break;
  }
  return unique;
}

function aggregateMetrics(steps) {
  let totalOutput = 0;
  let totalInput = 0;
  let totalCacheRead = 0;
  let timedOutput = 0;
  let totalDurationMs = 0;
  let peakTps = 0;
  let timedStepCount = 0;

  const modelMap = new Map();

  for (const s of steps) {
    totalOutput += s.output_tokens || 0;
    totalInput += s.input_tokens || 0;
    totalCacheRead += s.cache_read_tokens || 0;

    const key = s.model || 'gemini';
    let m = modelMap.get(key);
    if (!m) {
      m = {
        model: key,
        label: s.modelLabel || formatModelName(key),
        steps: 0,
        timedSteps: 0,
        outputTokens: 0,
        timedOutput: 0,
        inputTokens: 0,
        cacheReadTokens: 0,
        durationMs: 0,
        peakTps: 0,
      };
      modelMap.set(key, m);
    }

    m.steps += 1;
    m.outputTokens += s.output_tokens || 0;
    m.inputTokens += s.input_tokens || 0;
    m.cacheReadTokens += s.cache_read_tokens || 0;

    if (
      Number.isFinite(s.duration_ms) &&
      s.duration_ms > 0 &&
      Number.isFinite(s.tok_per_sec) &&
      s.tok_per_sec > 0 &&
      !(s.duration_ms <= 1000 && s.tok_per_sec > 600)
    ) {
      timedStepCount += 1;
      timedOutput += s.output_tokens || 0;
      totalDurationMs += s.duration_ms;
      if (s.tok_per_sec > peakTps) peakTps = s.tok_per_sec;

      m.timedSteps += 1;
      m.timedOutput += s.output_tokens || 0;
      m.durationMs += s.duration_ms;
      if (s.tok_per_sec > m.peakTps) m.peakTps = s.tok_per_sec;
    }
  }

  const avgTps = totalDurationMs > 0 ? Number((timedOutput / (totalDurationMs / 1000)).toFixed(1)) : 0;
  const totalPromptAll = totalInput + totalCacheRead;
  const cacheHitRate = totalPromptAll > 0 ? Math.round((totalCacheRead / totalPromptAll) * 100) : 0;

  const models = [...modelMap.values()]
    .map((m) => {
      const mTotalIn = m.inputTokens + m.cacheReadTokens;
      return {
        model: m.model,
        label: m.label,
        steps: m.steps,
        avgTps: m.durationMs > 0 ? Number((m.timedOutput / (m.durationMs / 1000)).toFixed(1)) : 0,
        peakTps: Number(m.peakTps.toFixed(1)),
        outputTokens: m.outputTokens,
        inputTokens: m.inputTokens,
        cacheReadTokens: m.cacheReadTokens,
        cacheHitRate: mTotalIn > 0 ? Math.round((m.cacheReadTokens / mTotalIn) * 100) : 0,
      };
    })
    .sort((a, b) => b.outputTokens - a.outputTokens);

  let latestTimedStep = null;
  for (let i = steps.length - 1; i >= 0; i--) {
    if (Number.isFinite(steps[i].tok_per_sec) && steps[i].tok_per_sec > 0) {
      latestTimedStep = steps[i];
      break;
    }
  }

  return {
    latestStep: latestTimedStep || steps[steps.length - 1] || null,
    summary: {
      avgTps,
      peakTps: Number(peakTps.toFixed(1)),
      totalOutput,
      totalInput,
      totalCacheRead,
      cacheHitRate,
      totalDurationMs,
      stepCount: steps.length,
      timedStepCount,
    },
    models,
  };
}

const app = new SidecarApp();

app.page('/', () => readFileSync(join(__dirname, 'index.html'), 'utf-8'));

for (const [route, [file, type]] of Object.entries(STATIC)) {
  app.api(route, () => new Response(readFileSync(join(__dirname, file), 'utf-8'), { contentType: type }), 'GET');
}

app.api(
  '/api/metrics',
  (data) => {
    if (data.auxWidth !== undefined) {
      const w = Number(data.auxWidth) || 0;
      auxPaneState = { width: w > 60 ? w : 0, ts: Date.now() };
    }
    const scope = data.scope === 'all' ? 'all' : 'current';
    const conv = data.conversationId || app.config.conversationId || '';

    if (scope === 'all') {
      const convIds = listRecentConversations(20);
      if (conv && ID_RE.test(conv) && !convIds.includes(conv)) {
        convIds.unshift(conv);
      }
      const allSteps = [];
      let live = { status: 'idle', startedAt: null, model: '', modelLabel: '', invocationNum: 0 };
      const sigParts = [];

      for (const cid of convIds) {
        const res = extractStepsForConversation(cid);
        sigParts.push(res.sig);
        allSteps.push(...res.steps);
        if (res.live.status === 'running' && (!live.startedAt || res.live.startedAt > live.startedAt)) {
          live = res.live;
        }
      }

      allSteps.sort((a, b) => a.timestamp - b.timestamp || a.step_index - b.step_index);
      const etag = `all|${sigParts.join(',')}`;
      if (data.etag && data.etag === etag) {
        return { scope, unchanged: true, etag, serverNow: Date.now() };
      }

      const agg = aggregateMetrics(allSteps);
      return {
        scope,
        conversationId: conv || null,
        conversationCount: convIds.length,
        serverNow: Date.now(),
        live,
        ...agg,
        steps: allSteps.slice(-60),
        etag,
      };
    }

    // Current conversation scope (fall back to most recent conversation if opened standalone).
    const targetConv = conv && ID_RE.test(conv) ? conv : listRecentConversations(1)[0] || '';
    if (!targetConv) {
      return {
        scope: 'current',
        conversationId: null,
        serverNow: Date.now(),
        live: { status: 'idle', startedAt: null, model: '', modelLabel: '', invocationNum: 0 },
        latestStep: null,
        summary: {
          avgTps: 0,
          peakTps: 0,
          totalOutput: 0,
          totalInput: 0,
          totalCacheRead: 0,
          cacheHitRate: 0,
          totalDurationMs: 0,
          stepCount: 0,
          timedStepCount: 0,
        },
        models: [],
        steps: [],
        etag: 'empty',
      };
    }

    const res = extractStepsForConversation(targetConv);
    const etag = `cur|${res.sig}`;
    if (data.etag && data.etag === etag) {
      return { scope: 'current', conversationId: targetConv, unchanged: true, etag, serverNow: Date.now() };
    }

    const agg = aggregateMetrics(res.steps);
    const lastStep = res.steps[res.steps.length - 1] || null;
    const contextTokens = lastStep ? (lastStep.input_tokens || 0) + (lastStep.cache_read_tokens || 0) : 0;
    const contextLimit = contextTokens > 1_048_576 ? 2_000_000 : 1_000_000;
    const contextPct = contextTokens > 0 ? Math.min(100, Math.round((contextTokens / contextLimit) * 100)) : 0;
    const todayTotals = getTodayTotalsCached();
    return {
      scope: 'current',
      conversationId: targetConv,
      serverNow: Date.now(),
      live: res.live,
      contextTokens,
      contextPct,
      todayOutputTokens: todayTotals.todayOutput || 0,
      ...agg,
      steps: res.steps.slice(-60),
      etag,
    };
  },
  'GET'
);

function formatShortModel(raw) {
  if (!raw || typeof raw !== 'string') return 'Gemini';
  const parts = raw.trim().toLowerCase().split('-');
  const effortMap = { low: 'L', medium: 'M', high: 'H', xhigh: 'XH', minimal: 'Min', max: 'Max' };
  let effort = '';
  if (parts.length > 2 && effortMap[parts[parts.length - 1]]) {
    effort = effortMap[parts.pop()];
  }
  if (parts[0] === 'gemini') parts.shift();
  if (parts.length >= 2 && /^\d+$/.test(parts[0]) && !['pro', 'flash', 'ultra', 'nano'].includes(parts[1])) {
    parts.shift();
  }
  const base = parts
    .map((p) => (/^\d+(\.\d+)?$/.test(p) ? p : p.charAt(0).toUpperCase() + p.slice(1)))
    .join(' ');
  return effort ? `${base}·${effort}` : (base || 'Gemini');
}

let todayStatsCache = { ts: 0, todayOutput: 0, todayInputAll: 0 };
function getTodayTotalsCached() {
  const now = Date.now();
  if (now - todayStatsCache.ts < 5000) return todayStatsCache;
  const startOfDay = new Date();
  startOfDay.setHours(0, 0, 0, 0);
  const dayMs = startOfDay.getTime();

  let todayOutput = 0;
  let todayInputAll = 0;
  for (const cid of listRecentConversations(25)) {
    const r = extractStepsForConversation(cid);
    for (const s of r.steps) {
      if ((s.timestamp || 0) >= dayMs) {
        todayOutput += s.output_tokens || 0;
        todayInputAll += (s.input_tokens || 0) + (s.cache_read_tokens || 0);
      }
    }
  }
  todayStatsCache = { ts: now, todayOutput, todayInputAll };
  return todayStatsCache;
}

function splitLatestTurnsFromTranscript(convId, mergedSteps) {
  const hookWrap = readHookState(convId);
  const transcriptPath = findTranscriptPath(convId, hookWrap);
  const transcriptWrap = transcriptPath ? readTranscriptCached(transcriptPath) : null;
  const entries = transcriptWrap?.entries || [];
  if (!entries.length) {
    return { currentTurnSteps: mergedSteps.slice(-1), prevTurnSteps: [], waitingFirstStep: false };
  }

  const byStepIdx = new Map(mergedSteps.map((s) => [s.step_index, s]));
  const userPositions = [];
  for (let i = 0; i < entries.length; i++) {
    if (entries[i]?.type === 'USER_INPUT') userPositions.push(i);
  }
  if (!userPositions.length) {
    return { currentTurnSteps: mergedSteps, prevTurnSteps: [], waitingFirstStep: false };
  }

  const lastUserPos = userPositions[userPositions.length - 1];
  const currentTurnSteps = [];
  for (let i = lastUserPos + 1; i < entries.length; i++) {
    if (entries[i]?.type === 'PLANNER_RESPONSE') {
      const m = byStepIdx.get(entries[i].step_index);
      if (m) currentTurnSteps.push(m);
    }
  }

  const prevTurnSteps = [];
  if (userPositions.length >= 2) {
    const prevUserPos = userPositions[userPositions.length - 2];
    for (let i = prevUserPos + 1; i < lastUserPos; i++) {
      if (entries[i]?.type === 'PLANNER_RESPONSE') {
        const m = byStepIdx.get(entries[i].step_index);
        if (m) prevTurnSteps.push(m);
      }
    }
  }

  return {
    currentTurnSteps,
    prevTurnSteps,
    waitingFirstStep: currentTurnSteps.length === 0,
  };
}

let lastUiFocus = { convId: '', ts: 0 };
let auxPaneState = { width: 0, ts: 0 };
let eventsDirCache = { dir: '', mtimeMs: 0, convId: '', ts: 0 };

function readLatestSidecarEventConv() {
  const candidates = [];
  const dataDir = process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR;
  if (dataDir) {
    candidates.push(join(dirname(dataDir), 'events'));
  }
  candidates.push(
    join(homedir(), '.gemini', 'antigravity', 'sidecar_data', 'token-speed-monitor', 'speed_panel', 'events')
  );

  for (const evDir of candidates) {
    try {
      const st = statSync(evDir);
      if (eventsDirCache.dir === evDir && eventsDirCache.mtimeMs === st.mtimeMs) {
        if (eventsDirCache.convId) return eventsDirCache;
        continue;
      }
      const files = readdirSync(evDir).filter((f) => f.endsWith('.json')).sort();
      if (!files.length) continue;
      const latestFile = join(evDir, files[files.length - 1]);
      const raw = JSON.parse(readFileSync(latestFile, 'utf-8'));
      const meta = raw?.payload?.conversationMetadata?.metadata;
      const cid = meta?.rootConversationId || '';
      const ts = Number(raw?.timestampMs) || statSync(latestFile).mtimeMs || 0;
      if (cid && ID_RE.test(cid)) {
        eventsDirCache = { dir: evDir, mtimeMs: st.mtimeMs, convId: cid, ts };
        return eventsDirCache;
      }
    } catch {}
  }
  return { convId: '', ts: 0 };
}

function resolveActiveConversationForHud() {
  const candidates = [];

  // 1. Sidecar host conversation-switch event (updates immediately when user clicks/switches chats in UI)
  const ev = readLatestSidecarEventConv();
  if (ev.convId) {
    candidates.push({ convId: ev.convId, ts: ev.ts });
  }

  // 2. Explicit UI focus ping from sidecar iframe (load / visibility / window focus)
  if (lastUiFocus.convId && ID_RE.test(lastUiFocus.convId)) {
    candidates.push({ convId: lastUiFocus.convId, ts: lastUiFocus.ts });
  }

  // 3. Explicit human message send (USER_EXPLICIT only — background agent loops/tools in other windows are ignored!)
  try {
    const ptr = JSON.parse(readFileSync(join(STATE_DIR, 'user-prompt-conv.json'), 'utf-8'));
    if (ptr?.conversationId && ID_RE.test(ptr.conversationId)) {
      candidates.push({ convId: ptr.conversationId, ts: Number(ptr.updatedAt) || 0 });
    }
  } catch {}

  if (candidates.length > 0) {
    candidates.sort((a, b) => b.ts - a.ts);
    return candidates[0].convId;
  }

  if (app.config?.conversationId && ID_RE.test(app.config.conversationId)) {
    return app.config.conversationId;
  }
  return listRecentConversations(1)[0] || '';
}

let hudAxTrusted = false;
let hudAxDiag = { matched: false, comp: '' };

app.api(
  '/api/hud-data',
  (data) => {
    if (data?.axTrusted !== undefined) {
      hudAxTrusted = data.axTrusted === '1' || data.axTrusted === 'true' || data.axTrusted === true;
    }
    if (data?.axMatched !== undefined) {
      hudAxDiag = {
        matched: data.axMatched === '1' || data.axMatched === 'true',
        comp: typeof data.comp === 'string' ? data.comp : '',
      };
    }
    const cfg = readHudConfig();
    const convId = resolveActiveConversationForHud();
    if (!convId) {
      return {
        hudEnabled: cfg.hudEnabled,
        hideAxHint: cfg.hideAxHint,
        resetSeq: cfg.resetSeq,
        promptAxSeq: cfg.promptAxSeq,
        serverNow: Date.now(),
        hasData: false,
        status: 'idle',
      };
    }

    const res = extractStepsForConversation(convId);
    const agg = aggregateMetrics(res.steps);
    const steps = res.steps;
    const lastStep = steps[steps.length - 1] || null;
    const latestTimed = agg.latestStep;

    const { currentTurnSteps, prevTurnSteps, waitingFirstStep } = splitLatestTurnsFromTranscript(convId, steps);
    const calcTurn = (arr) => {
      let out = 0, timedOut = 0, inp = 0, cache = 0, dur = 0;
      for (const s of arr) {
        out += s.output_tokens || 0;
        inp += s.input_tokens || 0;
        cache += s.cache_read_tokens || 0;
        if (Number.isFinite(s.duration_ms) && s.duration_ms > 0 && !(s.duration_ms <= 1000 && s.tok_per_sec > 600)) {
          dur += s.duration_ms;
          timedOut += s.output_tokens || 0;
        }
      }
      const avg = dur > 0 ? Number((timedOut / (dur / 1000)).toFixed(1)) : 0;
      const denom = inp + cache;
      const cachePct = denom > 0 ? Math.round((cache / denom) * 100) : (agg.summary.cacheHitRate || 0);
      return { out, avg, cachePct, dur, count: arr.length };
    };

    const curStats = calcTurn(currentTurnSteps);
    const prevStats = calcTurn(prevTurnSteps);
    const activeStats = curStats.count > 0 ? curStats : prevStats;

    const rawModel = res.live.model || latestTimed?.model || lastStep?.model || 'gemini';
    const recentTps = steps
      .filter((s) => Number.isFinite(s.tok_per_sec) && s.tok_per_sec > 0 && !(s.duration_ms <= 1000 && s.tok_per_sec > 600))
      .slice(-10)
      .map((s) => s.tok_per_sec);

    // Live Context Window size from the latest LLM step (input + cache_read)
    const contextTokens = lastStep ? (lastStep.input_tokens || 0) + (lastStep.cache_read_tokens || 0) : 0;
    const contextLimit = contextTokens > 1_048_576 ? 2_000_000 : 1_000_000;
    const contextPct = contextTokens > 0 ? Math.min(100, Math.round((contextTokens / contextLimit) * 100)) : 0;

    const hookWrap = readHookState(convId);
    const hookData = hookWrap?.data || {};
    const lastToolName = res.live.status === 'running' ? (hookData.lastToolName || '') : '';
    const turnToolCount = currentTurnSteps.reduce((acc, s) => acc + (s.tool_count || 0), 0);
    const todayTotals = getTodayTotalsCached();

    const activeAuxWidth = Date.now() - auxPaneState.ts < 2400 ? auxPaneState.width : 0;

    return {
      hudEnabled: cfg.hudEnabled,
      hideAxHint: cfg.hideAxHint,
      themeMode: cfg.themeMode,
      hostTheme: cfg.hostTheme,
      hudStyle: cfg.hudStyle,
      surfaceStyle: cfg.surfaceStyle,
      sizeMode: cfg.sizeMode,
      anchorPreset: cfg.anchorPreset,
      auxPaneWidth: activeAuxWidth,
      resetSeq: cfg.resetSeq,
      promptAxSeq: cfg.promptAxSeq,
      serverNow: Date.now(),
      hasData: steps.length > 0 || res.live.status === 'running',
      conversationId: convId,
      status: res.live.status,
      phase: hookData.phase || 'model',
      lastToolName,
      turnToolCount,
      waitingFirstStep: res.live.status === 'running' && waitingFirstStep,
      startedAt: res.live.startedAt,
      modelLabel: res.live.modelLabel || latestTimed?.modelLabel || lastStep?.modelLabel || 'Gemini',
      shortModel: formatShortModel(rawModel),
      latestTps: latestTimed?.tok_per_sec || 0,
      turnAvgTps: activeStats.avg || latestTimed?.tok_per_sec || 0,
      prevTurnTps: prevStats.avg || latestTimed?.tok_per_sec || 0,
      turnStepCount: curStats.count,
      displayStepCount: activeStats.count,
      turnOutputTokens: (res.live.status === 'running' ? curStats.out : activeStats.out) || 0,
      turnCachePct: activeStats.cachePct,
      turnDurationMs: activeStats.dur || latestTimed?.duration_ms || 0,
      contextTokens,
      contextPct,
      sessionAvgTps: agg.summary.avgTps || 0,
      sessionPeakTps: agg.summary.peakTps || 0,
      sessionOutputTokens: agg.summary.totalOutput || 0,
      todayOutputTokens: todayTotals.todayOutput || 0,
      recentTps,
    };
  },
  'GET'
);

app.api('/api/settings', () => ({ ...readHudConfig(), axTrusted: hudAxTrusted, axDiag: hudAxDiag }), 'GET');

app.api(
  '/api/focus-conv',
  (data) => {
    const cid = data.conversationId || '';
    if (cid && ID_RE.test(cid)) {
      lastUiFocus = { convId: cid, ts: Date.now() };
    }
    return { ok: true, conversationId: lastUiFocus.convId };
  },
  'GET'
);

app.api(
  '/api/pane-layout',
  (data) => {
    const w = Number(data.auxWidth) || 0;
    auxPaneState = { width: w > 60 ? w : 0, ts: Date.now() };
    return { ok: true, auxPaneWidth: auxPaneState.width };
  },
  'GET'
);

let hudChild = null;
let sidecarPort = 0;

function ensureHudBinary() {
  if (process.platform === 'win32') {
    if (!existsSync(HUD_WIN_SRC)) return null;
    ensureDir(join(PLUGIN_ROOT, 'bin'));
    let needBuild = !existsSync(HUD_WIN_BIN);
    if (!needBuild) {
      try {
        needBuild = statSync(HUD_WIN_SRC).mtimeMs > statSync(HUD_WIN_BIN).mtimeMs;
      } catch {
        needBuild = true;
      }
    }
    if (needBuild) {
      const winRoot = process.env.SYSTEMROOT || 'C:\\Windows';
      const fx64 = join(winRoot, 'Microsoft.NET', 'Framework64', 'v4.0.30319');
      const fx32 = join(winRoot, 'Microsoft.NET', 'Framework', 'v4.0.30319');
      const fxDir = existsSync(join(fx64, 'csc.exe')) ? fx64 : fx32;
      const cscPath = join(fxDir, 'csc.exe');
      const wpfDir = join(fxDir, 'WPF');
      if (!existsSync(cscPath)) {
        console.error('[hud] built-in Windows .NET Framework csc.exe not found at:', cscPath);
        return null;
      }
      try {
        execFileSync(
          cscPath,
          [
            '/nologo',
            '/optimize+',
            '/target:winexe',
            `/out:${HUD_WIN_BIN}`,
            `/lib:${wpfDir}`,
            '/r:System.Windows.Forms.dll',
            '/r:System.Drawing.dll',
            '/r:System.Web.Extensions.dll',
            '/r:UIAutomationClient.dll',
            '/r:UIAutomationTypes.dll',
            '/r:WindowsBase.dll',
            HUD_WIN_SRC,
          ],
          { stdio: 'pipe', windowsHide: true }
        );
      } catch (err) {
        console.error('[hud] failed to build Windows HUD binary:', err?.message || err);
        return null;
      }
    }
    return existsSync(HUD_WIN_BIN) ? HUD_WIN_BIN : null;
  }

  if (process.platform !== 'darwin' || !existsSync(HUD_SRC)) return null;
  ensureDir(join(HUD_APP_CONTENTS, 'MacOS'));
  if (!existsSync(HUD_PLIST)) {
    const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.antigravity.plugin.token-speed-hud</string>
  <key>CFBundleName</key>
  <string>TokenSpeedHUD</string>
  <key>CFBundleExecutable</key>
  <string>token-speed-hud</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
`;
    writeFileSync(HUD_PLIST, plist, 'utf-8');
  }
  const archMarker = join(HUD_APP_CONTENTS, '.built-arch');
  let needBuild = !existsSync(HUD_BIN);
  if (!needBuild) {
    try {
      const builtArch = existsSync(archMarker) ? readFileSync(archMarker, 'utf-8').trim() : '';
      needBuild = builtArch !== process.arch || statSync(HUD_SRC).mtimeMs > statSync(HUD_BIN).mtimeMs;
    } catch {
      needBuild = true;
    }
  }
  if (needBuild) {
    try {
      execFileSync(
        '/usr/bin/clang',
        [
          '-O2',
          '-fobjc-arc',
          '-framework',
          'Cocoa',
          '-framework',
          'CoreGraphics',
          '-framework',
          'ApplicationServices',
          HUD_SRC,
          '-o',
          HUD_BIN,
        ],
        { stdio: 'pipe' }
      );
      try {
        execFileSync(
          '/usr/bin/codesign',
          ['--force', '--deep', '--sign', '-', '--identifier', 'com.antigravity.plugin.token-speed-hud', join(PLUGIN_ROOT, 'bin', 'TokenSpeedHUD.app')],
          { stdio: 'pipe' }
        );
      } catch {}
      writeFileSync(archMarker, process.arch, 'utf-8');
    } catch (err) {
      console.error('[hud] failed to build HUD binary (on macOS, ensure Xcode Command Line Tools are installed via `xcode-select --install`):', err?.message || err);
      return null;
    }
  }
  return existsSync(HUD_BIN) ? HUD_BIN : null;
}

function syncHudProcess() {
  const cfg = readHudConfig();
  if (!cfg.hudEnabled || sidecarPort <= 0) {
    if (hudChild) {
      try { hudChild.kill('SIGTERM'); } catch {}
      hudChild = null;
    }
    return;
  }
  if (hudChild && hudChild.exitCode === null && !hudChild.killed) {
    return;
  }
  const hudExe = ensureHudBinary();
  if (!hudExe) return;

  ensureDir(STATE_DIR);
  if (!existsSync(HUD_CONFIG_PATH)) {
    writeHudConfig({});
  }

  const child = spawn(
    hudExe,
    ['--port', String(sidecarPort), '--ppid', String(process.pid), '--config', HUD_CONFIG_PATH],
    { stdio: 'ignore', detached: false, windowsHide: true }
  );
  hudChild = child;
  child.on('exit', () => {
    if (hudChild === child) {
      hudChild = null;
      // Auto-respawn after 1.5s if still enabled.
      setTimeout(() => {
        if (readHudConfig().hudEnabled) syncHudProcess();
      }, 1500);
    }
  });
}

app.api(
  '/api/update-settings',
  (data) => {
    const cur = readHudConfig();
    const patch = {};
    if (data.hudEnabled !== undefined) {
      patch.hudEnabled = data.hudEnabled === true || data.hudEnabled === 'true';
    }
    if (data.chatSummaryEnabled !== undefined) {
      patch.chatSummaryEnabled = data.chatSummaryEnabled === true || data.chatSummaryEnabled === 'true';
    }
    if (typeof data.themeMode === 'string' && ['auto', 'light', 'dark'].includes(data.themeMode)) {
      patch.themeMode = data.themeMode;
    }
    if (typeof data.hostTheme === 'string' && ['light', 'dark'].includes(data.hostTheme)) {
      patch.hostTheme = data.hostTheme;
    }
    if (typeof data.hudStyle === 'string' && ['pro', 'standard', 'minimal'].includes(data.hudStyle)) {
      patch.hudStyle = data.hudStyle;
    }
    if (typeof data.surfaceStyle === 'string' && ['seamless', 'card'].includes(data.surfaceStyle)) {
      patch.surfaceStyle = data.surfaceStyle;
    }
    if (typeof data.sizeMode === 'string' && ['small', 'medium', 'large'].includes(data.sizeMode)) {
      patch.sizeMode = data.sizeMode;
    }
    if (typeof data.anchorPreset === 'string' && ['above_input', 'center', 'right', 'left'].includes(data.anchorPreset)) {
      patch.anchorPreset = data.anchorPreset;
    }
    if (data.hideAxHint !== undefined) {
      patch.hideAxHint = data.hideAxHint === true || data.hideAxHint === 'true';
    }
    if (data.resetPosition === 'true' || data.resetPosition === true) {
      patch.offsetX = 0;
      patch.offsetY = 0;
      patch.resetSeq = (cur.resetSeq || 0) + 1;
    }
    if (data.promptAx === 'true' || data.promptAx === true) {
      patch.hideAxHint = false;
      patch.promptAxSeq = (cur.promptAxSeq || 0) + 1;
    }
    const updated = writeHudConfig(patch);
    syncHudProcess();
    return { ...updated, axTrusted: hudAxTrusted };
  },
  'GET'
);

const cleanupHud = () => {
  if (hudChild) {
    try { hudChild.kill('SIGTERM'); } catch {}
    hudChild = null;
  }
};
process.on('SIGTERM', () => { cleanupHud(); process.exit(0); });
process.on('SIGINT', () => { cleanupHud(); process.exit(0); });
process.on('exit', cleanupHud);

app.run().then((server) => {
  sidecarPort = server?.address?.()?.port || 0;
  syncHudProcess();
});
