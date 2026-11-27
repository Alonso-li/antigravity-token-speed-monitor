(() => {
  const POLL_MS = 900;
  const $ = (id) => document.getElementById(id);

  const params = new URLSearchParams(location.search);
  const currentConv = () => window.sidecar?.conversationId || params.get('conversationId') || '';

  // Sync light/dark theme with Antigravity host CSS variables from preload.js.
  function syncScheme() {
    const probe = document.createElement('span');
    probe.style.cssText = 'position:absolute;visibility:hidden;color:var(--background, #f7f7f8)';
    document.documentElement.appendChild(probe);
    const c = getComputedStyle(probe).color;
    probe.remove();
    const nums = (c.match(/[\d.]+/g) || []).map(Number);
    if (nums.length < 3) return;
    const scale = c.startsWith('color(') ? 1 : 255;
    const [r, g, b] = nums.slice(0, 3).map((v) => v / scale);
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const theme = lum < 0.5 ? 'dark' : 'light';
    if (document.documentElement.dataset.theme !== theme) {
      document.documentElement.dataset.theme = theme;
      const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
      f(`/api/update-settings?hostTheme=${theme}`, { method: 'GET' }).catch(() => {});
    }
  }
  syncScheme();
  new MutationObserver(syncScheme).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['style'],
  });

  const state = {
    scope: 'current',
    etag: '',
    data: null,
    serverOffsetMs: 0,
    rafId: 0,
  };

  // --- SVG Gauge geometry: 220° arc centered at (130, 130), radius 92 ---
  const CX = 130;
  const CY = 130;
  const R = 92;
  const START_DEG = 160;
  const SWEEP_DEG = 220;

  function polarToXY(cx, cy, r, angleDeg) {
    const rad = (angleDeg * Math.PI) / 180;
    return [cx + r * Math.cos(rad), cy + r * Math.sin(rad)];
  }

  function describeArc(cx, cy, r, startDeg, endDeg) {
    const [sx, sy] = polarToXY(cx, cy, r, startDeg);
    const [ex, ey] = polarToXY(cx, cy, r, endDeg);
    const largeArc = endDeg - startDeg > 180 ? 1 : 0;
    return `M ${sx.toFixed(2)} ${sy.toFixed(2)} A ${r} ${r} 0 ${largeArc} 1 ${ex.toFixed(2)} ${ey.toFixed(2)}`;
  }

  const ARC_D = describeArc(CX, CY, R, START_DEG, START_DEG + SWEEP_DEG);
  const ARC_LEN = (SWEEP_DEG / 360) * 2 * Math.PI * R;

  function initGauge() {
    const track = $('gauge-track');
    const arc = $('gauge-arc');
    track.setAttribute('d', ARC_D);
    arc.setAttribute('d', ARC_D);
    arc.style.strokeDasharray = `${ARC_LEN.toFixed(2)}`;
    arc.style.strokeDashoffset = `${ARC_LEN.toFixed(2)}`;
    renderGaugeTicks(200);
  }

  let lastMaxScale = 0;
  function chooseScale(val, peak) {
    const top = Math.max(val || 0, peak || 0);
    if (top <= 90) return 100;
    if (top <= 180) return 200;
    if (top <= 360) return 400;
    return 600;
  }

  function renderGaugeTicks(maxScale) {
    if (lastMaxScale === maxScale) return;
    lastMaxScale = maxScale;
    const g = $('gauge-ticks');
    g.innerHTML = '';
    const steps = 4;
    for (let i = 0; i <= steps; i++) {
      const frac = i / steps;
      const deg = START_DEG + frac * SWEEP_DEG;
      const [lx, ly] = polarToXY(CX, CY, R + 18, deg);
      const t = document.createElementNS('http://www.w3.org/2000/svg', 'text');
      t.setAttribute('x', lx.toFixed(1));
      t.setAttribute('y', (ly + 3).toFixed(1));
      t.textContent = String(Math.round(maxScale * frac));
      g.appendChild(t);
    }
  }

  function setGauge(tps, peakTps) {
    const maxScale = chooseScale(tps, peakTps);
    renderGaugeTicks(maxScale);
    const clamped = Math.max(0, Math.min(maxScale, Number(tps) || 0));
    const ratio = maxScale > 0 ? clamped / maxScale : 0;
    const offset = ARC_LEN * (1 - ratio);
    $('gauge-arc').style.strokeDashoffset = `${offset.toFixed(2)}`;

    // Needle: -110deg (leftmost) to +110deg (rightmost)
    const needleAngle = -110 + ratio * SWEEP_DEG;
    $('gauge-needle').setAttribute('transform', `rotate(${needleAngle.toFixed(1)} ${CX} ${CY})`);
  }

  // --- Formatting helpers ---
  function fmtTokens(n) {
    const num = Number(n) || 0;
    if (num >= 1_000_000) return `${(num / 1_000_000).toFixed(2)}M`;
    if (num >= 10_000) return `${(num / 1_000).toFixed(1)}k`;
    if (num >= 1_000) return `${(num / 1_000).toFixed(2)}k`;
    return String(Math.round(num));
  }

  function fmtSpeed(tps) {
    if (!Number.isFinite(tps) || tps <= 0) return '—';
    return tps >= 100 ? String(Math.round(tps)) : tps.toFixed(1);
  }

  function fmtDur(ms) {
    if (!Number.isFinite(ms) || ms <= 0) return '0.0s';
    const sec = ms / 1000;
    if (sec < 60) return `${sec.toFixed(1)}s`;
    const m = Math.floor(sec / 60);
    const s = Math.floor(sec % 60).toString().padStart(2, '0');
    return `${m}m${s}s`;
  }

  function speedClass(tps) {
    if (!Number.isFinite(tps) || tps <= 0) return '';
    if (tps >= 100) return 'fast';
    if (tps >= 45) return 'mid';
    return 'slow';
  }

  // --- Live smooth timer while model is generating ---
  function tickLiveTimer() {
    const live = state.data?.live;
    if (live && live.status === 'running' && Number.isFinite(live.startedAt)) {
      const nowServer = Date.now() + state.serverOffsetMs;
      const elapsedSec = Math.max(0, (nowServer - live.startedAt) / 1000);
      const secText = `${elapsedSec.toFixed(1)}s`;
      $('running-timer').textContent = secText;
      $('live-text').textContent = `生成中 · ${secText}`;
      state.rafId = requestAnimationFrame(tickLiveTimer);
    } else {
      state.rafId = 0;
    }
  }

  function startOrStopLiveTimer() {
    const live = state.data?.live;
    const isRunning = Boolean(live && live.status === 'running' && Number.isFinite(live.startedAt));
    $('gauge-card').classList.toggle('is-running', isRunning);
    $('running-bar').classList.toggle('hidden', !isRunning);
    const pill = $('live-pill');
    pill.classList.toggle('running', isRunning);
    pill.classList.toggle('idle', !isRunning);

    if (isRunning) {
      $('running-label').textContent = `${live.modelLabel || 'Gemini'} 生成中…`;
      if (!state.rafId) {
        state.rafId = requestAnimationFrame(tickLiveTimer);
      }
    } else {
      if (state.rafId) {
        cancelAnimationFrame(state.rafId);
        state.rafId = 0;
      }
      $('live-text').textContent = state.scope === 'all' && state.data?.conversationCount
        ? `已汇总 ${state.data.conversationCount} 个对话`
        : '就绪';
    }
  }

  // --- Render Trend Chart ---
  function renderChart(steps, avgTps) {
    const svg = $('trend-svg');
    const empty = $('chart-empty');
    const tooltip = $('chart-tooltip');
    const timed = (steps || []).filter((s) => Number.isFinite(s.tok_per_sec) && s.tok_per_sec > 0);

    svg.innerHTML = '';
    tooltip.classList.add('hidden');

    if (timed.length === 0) {
      empty.classList.remove('hidden');
      return;
    }
    empty.classList.add('hidden');

    const W = 360;
    const H = 116;
    const padL = 10;
    const padR = 10;
    const padT = 14;
    const padB = 14;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const maxVal = Math.max(20, ...timed.map((s) => s.tok_per_sec)) * 1.12;
    const pts = timed.map((s, i) => {
      const x = timed.length === 1 ? padL + plotW / 2 : padL + (i / (timed.length - 1)) * plotW;
      const y = padT + plotH - (s.tok_per_sec / maxVal) * plotH;
      return { x, y, step: s };
    });

    const ns = 'http://www.w3.org/2000/svg';

    // Gradient defs
    const defs = document.createElementNS(ns, 'defs');
    const grad = document.createElementNS(ns, 'linearGradient');
    grad.setAttribute('id', 'area-grad');
    grad.setAttribute('x1', '0');
    grad.setAttribute('y1', '0');
    grad.setAttribute('x2', '0');
    grad.setAttribute('y2', '1');
    const s1 = document.createElementNS(ns, 'stop');
    s1.setAttribute('offset', '0%');
    s1.setAttribute('stop-color', '#38bdf8');
    s1.setAttribute('stop-opacity', '0.32');
    const s2 = document.createElementNS(ns, 'stop');
    s2.setAttribute('offset', '100%');
    s2.setAttribute('stop-color', '#38bdf8');
    s2.setAttribute('stop-opacity', '0.02');
    grad.append(s1, s2);
    defs.appendChild(grad);
    svg.appendChild(defs);

    // Avg dashed reference line
    if (avgTps > 0) {
      const avgY = padT + plotH - (avgTps / maxVal) * plotH;
      const line = document.createElementNS(ns, 'line');
      line.setAttribute('x1', String(padL));
      line.setAttribute('x2', String(W - padR));
      line.setAttribute('y1', avgY.toFixed(1));
      line.setAttribute('y2', avgY.toFixed(1));
      line.setAttribute('stroke', 'currentColor');
      line.setAttribute('stroke-opacity', '0.22');
      line.setAttribute('stroke-dasharray', '3 3');
      svg.appendChild(line);
    }

    // Area + polyline
    if (pts.length > 1) {
      const polyPoints = pts.map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' ');
      const areaD = `M ${pts[0].x.toFixed(1)} ${(padT + plotH).toFixed(1)} ` +
        pts.map((p) => `L ${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(' ') +
        ` L ${pts[pts.length - 1].x.toFixed(1)} ${(padT + plotH).toFixed(1)} Z`;

      const area = document.createElementNS(ns, 'path');
      area.setAttribute('d', areaD);
      area.setAttribute('fill', 'url(#area-grad)');
      svg.appendChild(area);

      const line = document.createElementNS(ns, 'polyline');
      line.setAttribute('points', polyPoints);
      line.setAttribute('fill', 'none');
      line.setAttribute('stroke', '#38bdf8');
      line.setAttribute('stroke-width', '2');
      line.setAttribute('stroke-linejoin', 'round');
      line.setAttribute('stroke-linecap', 'round');
      svg.appendChild(line);
    }

    // Dots with hover tooltip
    for (const p of pts) {
      const c = document.createElementNS(ns, 'circle');
      c.setAttribute('cx', p.x.toFixed(1));
      c.setAttribute('cy', p.y.toFixed(1));
      c.setAttribute('r', pts.length > 25 ? '2.8' : '3.8');
      c.setAttribute('fill', p.step.exact ? '#38bdf8' : '#94a3b8');
      c.setAttribute('stroke', 'var(--ts-card)');
      c.setAttribute('stroke-width', '1.5');
      c.style.cursor = 'pointer';
      c.addEventListener('mouseenter', () => {
        const s = p.step;
        tooltip.textContent = `#${s.step_index} · ${fmtSpeed(s.tok_per_sec)} tok/s · out ${fmtTokens(s.output_tokens)} · ${fmtDur(s.duration_ms)}`;
        tooltip.classList.remove('hidden');
      });
      c.addEventListener('mouseleave', () => {
        tooltip.classList.add('hidden');
      });
      svg.appendChild(c);
    }
  }

  // --- Render Models ---
  function renderModels(models) {
    const sec = $('models-section');
    const list = $('models-list');
    if (!models || models.length === 0) {
      sec.classList.add('hidden');
      return;
    }
    sec.classList.remove('hidden');
    $('models-count').textContent = `${models.length} 个模型`;
    list.innerHTML = '';
    for (const m of models) {
      const row = document.createElement('div');
      row.className = 'model-row';
      row.innerHTML = `
        <div>
          <div class="model-name"></div>
          <div class="model-sub"></div>
        </div>
        <div class="model-speed">
          <div class="model-avg"></div>
          <div class="model-sub"></div>
        </div>
      `;
      row.querySelector('.model-name').textContent = m.label || m.model;
      row.querySelectorAll('.model-sub')[0].textContent = `${m.steps} 步 · out ${fmtTokens(m.outputTokens)} · 缓存 ${m.cacheHitRate}%`;
      row.querySelector('.model-avg').textContent = m.avgTps > 0 ? `${fmtSpeed(m.avgTps)} tok/s` : '—';
      row.querySelectorAll('.model-sub')[1].textContent = m.peakTps > 0 ? `峰值 ${fmtSpeed(m.peakTps)}` : '暂无计时';
      list.appendChild(row);
    }
  }

  // --- Render Steps Timeline ---
  function renderSteps(steps) {
    const list = $('steps-list');
    if (!steps || steps.length === 0) {
      list.innerHTML = '<div class="empty-inline">发送一条消息即可开始测速</div>';
      return;
    }
    list.innerHTML = '';
    const rev = [...steps].reverse().slice(0, 40);
    for (const s of rev) {
      const totalIn = (s.input_tokens || 0) + (s.cache_read_tokens || 0);
      const cachePct = totalIn > 0 ? Math.round(((s.cache_read_tokens || 0) / totalIn) * 100) : 0;
      const row = document.createElement('div');
      row.className = 'step-row';

      const left = document.createElement('div');
      left.className = 'step-left';

      const titleLine = document.createElement('div');
      titleLine.className = 'step-title-line';

      const idxEl = document.createElement('span');
      idxEl.className = 'step-idx';
      idxEl.textContent = `#${s.step_index}`;

      const modelEl = document.createElement('span');
      modelEl.className = 'step-model';
      modelEl.textContent = s.modelLabel || s.model;

      const tagEl = document.createElement('span');
      tagEl.className = `step-tag ${s.has_tool_calls ? '' : 'final'}`;
      tagEl.textContent = s.has_tool_calls ? `工具 ×${s.tool_count || 1}` : '最终回复';

      titleLine.append(idxEl, modelEl, tagEl);

      const detail = document.createElement('div');
      detail.className = 'step-detail';
      const durStr = s.duration_ms ? fmtDur(s.duration_ms) : '—';
      detail.textContent = `out ${fmtTokens(s.output_tokens)} · in ${fmtTokens(totalIn)} (${cachePct}% cache) · ${durStr}`;

      left.append(titleLine, detail);

      const badge = document.createElement('div');
      badge.className = `speed-badge ${speedClass(s.tok_per_sec)}`;
      badge.textContent = s.tok_per_sec ? `${fmtSpeed(s.tok_per_sec)} tok/s` : '—';

      row.append(left, badge);
      list.appendChild(row);
    }
  }

  // --- Main Render ---
  function render(data) {
    const latest = data.latestStep;
    const sum = data.summary || {};

    const heroTps = latest?.tok_per_sec || sum.avgTps || 0;
    $('gauge-value').textContent = fmtSpeed(heroTps);
    setGauge(heroTps, sum.peakTps || heroTps);

    if (latest) {
      $('gauge-sub').textContent = latest.has_tool_calls
        ? `最近一步（工具调用 #${latest.step_index}）`
        : `最近回复（Step #${latest.step_index}）`;
      $('meta-model').textContent = latest.modelLabel || latest.model || 'Gemini';
      $('meta-tokens').textContent = `输出 ${fmtTokens(latest.output_tokens)}`;
      $('meta-dur').textContent = latest.duration_ms ? `耗时 ${fmtDur(latest.duration_ms)}` : '耗时 —';
      $('meta-mode').textContent = latest.exact ? 'Hook 精确计时' : (latest.duration_ms ? '日志估算' : '待新对话计时');
    } else {
      $('gauge-sub').textContent = '等待模型响应…';
      $('meta-model').textContent = '—';
      $('meta-tokens').textContent = '输出 —';
      $('meta-dur').textContent = '耗时 —';
      $('meta-mode').textContent = '就绪';
    }

    $('stat-avg').textContent = fmtSpeed(sum.avgTps);
    $('stat-peak').textContent = fmtSpeed(sum.peakTps);
    $('stat-out').textContent = fmtTokens(sum.totalOutput);
    $('stat-steps').textContent = `${sum.stepCount || 0} 步`;
    $('stat-cache').textContent = String(sum.cacheHitRate || 0);
    $('stat-in').textContent = `输入 ${fmtTokens((sum.totalInput || 0) + (sum.totalCacheRead || 0))}`;
    $('stat-dur').textContent = fmtDur(sum.totalDurationMs);
    $('stat-timed').textContent = `已计时 ${sum.timedStepCount || 0} 步`;

    const ctxCard = $('context-card');
    if (ctxCard) {
      const ctxTok = Number(data.contextTokens) || 0;
      const ctxPct = Number(data.contextPct) || 0;
      $('ctx-readout').textContent = ctxTok > 0 ? `${fmtTokens(ctxTok)} (${ctxPct}%)` : '—';
      const fill = $('ctx-fill');
      fill.style.width = `${Math.min(100, Math.max(ctxTok > 0 ? 3 : 0, ctxPct))}%`;
      fill.classList.toggle('warn', ctxPct >= 55 && ctxPct < 80);
      fill.classList.toggle('danger', ctxPct >= 80);
      const todayOut = Number(data.todayOutputTokens) || 0;
      $('today-out').textContent = todayOut > 0 ? `今日 ↑${fmtTokens(todayOut)}` : '今日 ↑0';
    }

    renderChart(data.steps, sum.avgTps || 0);
    renderModels(data.models);
    renderSteps(data.steps);
    startOrStopLiveTimer();
  }

  async function fetchMetrics() {
    try {
      const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
      const q = new URLSearchParams();
      q.set('scope', state.scope);
      const cid = currentConv();
      if (cid) q.set('conversationId', cid);
      if (document.visibilityState === 'visible' && window.innerWidth > 60) {
        q.set('auxWidth', String(Math.round(window.innerWidth)));
      }
      if (state.etag) q.set('etag', state.etag);

      const res = await f(`/api/metrics?${q.toString()}`, { method: 'GET' });
      if (!res.ok) return;
      const json = await res.json();
      if (Number.isFinite(json.serverNow)) {
        state.serverOffsetMs = json.serverNow - Date.now();
      }
      if (json.unchanged) {
        startOrStopLiveTimer();
        return;
      }
      state.etag = json.etag || '';
      state.data = json;
      render(json);
    } catch (err) {
      $('gauge-sub').textContent = `加载出错: ${err?.message || err}`;
    }
  }

  // Scope tabs
  document.querySelectorAll('.scope-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      const next = btn.dataset.scope;
      if (next === state.scope) return;
      state.scope = next;
      state.etag = '';
      document.querySelectorAll('.scope-btn').forEach((b) => {
        const active = b.dataset.scope === next;
        b.classList.toggle('active', active);
        b.setAttribute('aria-selected', String(active));
      });
      fetchMetrics();
    });
  });

  // HUD & Chat Summary settings controls
  function applySettingsUi(cfg) {
    const hudOn = cfg.hudEnabled !== false;
    const chatOn = cfg.chatSummaryEnabled !== false;
    const axTrusted = cfg.axTrusted === true;
    const btnHud = $('btn-toggle-hud');
    const btnChat = $('btn-toggle-chat');
    const btnAx = $('btn-prompt-ax');
    const axDesc = $('ax-status-desc');
    if (btnHud) {
      btnHud.classList.toggle('on', hudOn);
      btnHud.setAttribute('aria-pressed', String(hudOn));
      btnHud.textContent = hudOn ? '已开启' : '已关闭';
    }
    if (btnChat) {
      btnChat.classList.toggle('on', chatOn);
      btnChat.setAttribute('aria-pressed', String(chatOn));
      btnChat.textContent = chatOn ? '已开启' : '已关闭';
    }
    if (btnAx) {
      btnAx.classList.toggle('on', axTrusted);
      btnAx.textContent = axTrusted ? '✓ 已激活' : '授权开启';
      btnAx.disabled = axTrusted;
    }
    const selStyle = $('sel-hud-style');
    const selSize = $('sel-hud-size');
    if (selStyle && cfg.hudStyle) selStyle.value = cfg.hudStyle;
    if (selSize && cfg.sizeMode) selSize.value = cfg.sizeMode;
    if (axDesc) {
      axDesc.textContent = axTrusted
        ? '已启用原生像素级输入框追踪：开关左右侧栏、分屏并排或多行输入均 1px 实时贴合'
        : '点击右侧按钮（或速度条提示胶囊）在「系统设置 → 隐私与安全性 → 屏幕录制」勾选 TokenSpeedHUD 以识别输入框边界';
    }
  }

  async function loadSettings() {
    try {
      const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
      const res = await f('/api/settings', { method: 'GET' });
      if (res.ok) applySettingsUi(await res.json());
    } catch {}
  }

  async function updateSettings(paramsObj) {
    try {
      const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
      const q = new URLSearchParams(paramsObj);
      const res = await f(`/api/update-settings?${q.toString()}`, { method: 'GET' });
      if (res.ok) applySettingsUi(await res.json());
    } catch {}
  }

  $('btn-toggle-hud')?.addEventListener('click', () => {
    const curOn = $('btn-toggle-hud').classList.contains('on');
    updateSettings({ hudEnabled: String(!curOn) });
  });

  $('btn-toggle-chat')?.addEventListener('click', () => {
    const curOn = $('btn-toggle-chat').classList.contains('on');
    updateSettings({ chatSummaryEnabled: String(!curOn) });
  });

  $('btn-reset-hud')?.addEventListener('click', () => {
    updateSettings({ resetPosition: 'true', hudEnabled: 'true' });
  });

  $('btn-prompt-ax')?.addEventListener('click', () => {
    updateSettings({ promptAx: 'true', hideAxHint: 'false' });
  });

  $('sel-hud-style')?.addEventListener('change', (e) => {
    updateSettings({ hudStyle: e.target.value });
  });

  $('sel-hud-size')?.addEventListener('change', (e) => {
    updateSettings({ sizeMode: e.target.value });
  });

  function notifyFocusConv() {
    const cid = currentConv();
    if (!cid) return;
    const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
    f(`/api/focus-conv?conversationId=${encodeURIComponent(cid)}`, { method: 'GET' }).catch(() => {});
  }

  function reportPaneWidth() {
    const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
    const w = document.visibilityState === 'visible' ? Math.round(window.innerWidth || 0) : 0;
    f(`/api/pane-layout?auxWidth=${w}`, { method: 'GET' }).catch(() => {});
  }

  window.addEventListener('focus', notifyFocusConv);
  window.addEventListener('resize', reportPaneWidth);
  window.addEventListener('pagehide', () => {
    const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
    f('/api/pane-layout?auxWidth=0', { method: 'GET' }).catch(() => {});
  });
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') notifyFocusConv();
    reportPaneWidth();
  });

  initGauge();
  notifyFocusConv();
  reportPaneWidth();
  loadSettings();
  fetchMetrics();
  setInterval(fetchMetrics, POLL_MS);
  setInterval(loadSettings, 2500);
})();
