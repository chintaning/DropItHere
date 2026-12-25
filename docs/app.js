const tabList = document.querySelector('[role="tablist"]');
const tabs = Array.from(document.querySelectorAll('[role="tab"]'));
const panels = Array.from(document.querySelectorAll('[role="tabpanel"]'));

function activateTab(nextTab, focusTab = false) {
  for (const tab of tabs) {
    const selected = tab === nextTab;
    tab.setAttribute('aria-selected', String(selected));
    tab.tabIndex = selected ? 0 : -1;
  }

  for (const panel of panels) {
    const isMatch = panel.getAttribute('aria-labelledby') === nextTab.id;
    if (isMatch) {
      panel.removeAttribute('hidden');
      panel.tabIndex = 0;
    } else {
      panel.setAttribute('hidden', 'until-found');
      panel.removeAttribute('tabindex');
    }
  }

  if (focusTab) {
    nextTab.focus();
  }
  nextTab.scrollIntoView({ block: 'nearest', inline: 'nearest' });
}

if (tabList && tabs.length > 0) {
  tabList.addEventListener('click', (event) => {
    const tab = event.target.closest('[role="tab"]');
    if (tab) {
      activateTab(tab);
    }
  });

  tabList.addEventListener('keydown', (event) => {
    const currentIndex = tabs.indexOf(document.activeElement);
    if (currentIndex === -1) return;

    let nextIndex = null;
    if (event.key === 'ArrowRight') nextIndex = (currentIndex + 1) % tabs.length;
    if (event.key === 'ArrowLeft') nextIndex = (currentIndex - 1 + tabs.length) % tabs.length;
    if (event.key === 'Home') nextIndex = 0;
    if (event.key === 'End') nextIndex = tabs.length - 1;

    if (nextIndex !== null) {
      event.preventDefault();
      activateTab(tabs[nextIndex], true);
    }
  });

  for (const panel of panels) {
    panel.addEventListener('beforematch', () => {
      const targetTabId = panel.getAttribute('aria-labelledby');
      const matchingTab = tabs.find((tab) => tab.id === targetTabId);
      if (matchingTab) {
        activateTab(matchingTab);
      }
    });
  }
}

// Interactive Hero Tray Controls
const previewCanvas = document.getElementById('preview-canvas');
const previewButtons = Array.from(document.querySelectorAll('[data-preview]'));
const previewEmpty = document.getElementById('preview-empty');
const previewStaged = document.getElementById('preview-staged');
const previewCaption = document.getElementById('preview-caption');
const previewBadge = document.getElementById('preview-badge');

if (previewCanvas && previewButtons.length > 0) {
  const previewCopy = {
    stacked: { caption: '3 PNGs \u00B7 4.2 MB', showMove: false },
    edge: { caption: 'Edge peek \u00B7 Hover to open', showMove: false },
    move: { caption: 'Hold \u2325 to move files', showMove: true },
  };

  for (const button of previewButtons) {
    button.addEventListener('click', () => {
      const mode = button.dataset.preview || 'empty';
      previewCanvas.dataset.state = mode;

      for (const btn of previewButtons) {
        btn.setAttribute('aria-pressed', String(btn === button));
      }

      const isEmpty = mode === 'empty';
      if (previewEmpty) previewEmpty.hidden = !isEmpty;
      if (previewStaged) previewStaged.hidden = isEmpty;

      if (!isEmpty && previewCaption && previewCopy[mode]) {
        previewCaption.textContent = previewCopy[mode].caption;
      }
      if (!isEmpty && previewBadge && previewCopy[mode]) {
        previewBadge.hidden = !previewCopy[mode].showMove;
      }
    });
  }
}

// Sync latest GitHub Release download link & version badge automatically
async function hydrateLatestRelease() {
  const downloadCTA = document.getElementById('download-cta');
  const downloadVersionLabel = document.getElementById('download-version-label');
  const versionBadge = document.getElementById('version-badge');
  if (!downloadCTA || !downloadVersionLabel || !versionBadge) return;

  try {
    const response = await fetch('https://api.github.com/repos/chintaning/DropItHere/releases/latest', {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!response.ok) return;

    const release = await response.json();
    if (!release || release.draft || release.prerelease) return;

    const assets = Array.isArray(release.assets) ? release.assets : [];
    const dmgAsset = assets.find((asset) => String(asset.name || '').toLowerCase().endsWith('.dmg'));
    const tag = String(release.tag_name || '').trim();
    const cleanTag = tag.startsWith('v') ? tag : `v${tag}`;

    if (dmgAsset?.browser_download_url) {
      downloadCTA.href = dmgAsset.browser_download_url;
    }
    if (tag) {
      downloadVersionLabel.textContent = `${cleanTag} DMG`;
      versionBadge.textContent = `macOS 14+ \u00B7 ${cleanTag}`;
    }
  } catch {
    // Keep static v1.3 fallback URL when offline or rate-limited.
  }
}

hydrateLatestRelease();

// Gray dotted texture with slow, very high-scale turbulent displacement
function initTurbulentDots() {
  const atmosphere = document.getElementById('bg-atmosphere');
  const canvas = document.getElementById('dots-canvas');
  if (!atmosphere || !canvas) return;

  const gl = canvas.getContext('webgl', {
    alpha: true,
    antialias: false,
    depth: false,
    stencil: false,
    premultipliedAlpha: true,
    powerPreference: 'low-power',
  });
  if (!gl) return;

  const vertexSrc = `
    attribute vec2 a_pos;
    void main() {
      gl_Position = vec4(a_pos, 0.0, 1.0);
    }
  `;

  const fragmentSrc = `
    precision highp float;
    uniform vec2 u_resolution;
    uniform float u_dpr;
    uniform float u_time;

    float hash31(vec3 p) {
      p = fract(p * 0.1031);
      p += dot(p, p.yzx + 33.33);
      return fract((p.x + p.y) * p.z);
    }

    float noise3(vec3 x) {
      vec3 i = floor(x);
      vec3 f = fract(x);
      vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

      float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
      float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
      float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
      float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
      float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
      float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
      float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
      float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

      float nx00 = mix(n000, n100, u.x);
      float nx10 = mix(n010, n110, u.x);
      float nx01 = mix(n001, n101, u.x);
      float nx11 = mix(n011, n111, u.x);

      float nxy0 = mix(nx00, nx10, u.y);
      float nxy1 = mix(nx01, nx11, u.y);

      return mix(nxy0, nxy1, u.z) * 2.0 - 1.0;
    }

    float fbm(vec3 p) {
      float value = 0.0;
      float amp = 0.58;
      mat2 rot = mat2(0.80, 0.60, -0.60, 0.80);
      for (int i = 0; i < 2; i++) {
        value += amp * noise3(p);
        p.xy = rot * (p.xy * 1.85);
        p.z *= 1.3;
        amp *= 0.45;
      }
      return value;
    }

    void main() {
      vec2 px = gl_FragCoord.xy / u_dpr;
      vec2 st = (gl_FragCoord.xy - 0.5 * u_resolution.xy) / min(u_resolution.x, u_resolution.y);

      // Very high-scale spatial waves evolving smoothly
      float t = u_time * 0.095;
      vec2 nPos = st * 0.58;

      vec2 warp = vec2(
        fbm(vec3(nPos + vec2(1.7, 3.2), t * 0.7)),
        fbm(vec3(nPos + vec2(5.9, 1.4), -t * 0.6))
      );

      vec2 disp = vec2(
        fbm(vec3(nPos + 0.6 * warp + vec2(2.3, 6.8), t)),
        fbm(vec3(nPos + 0.6 * warp + vec2(8.1, 2.9), t * 0.85 + 7.4))
      );

      vec2 warpedPx = px + disp * 115.0;

      float spacing = 24.0;
      vec2 cell = (fract(warpedPx / spacing) - 0.5) * spacing;
      float d = length(cell);

      float radius = 1.25;
      float dotMask = 1.0 - smoothstep(radius - 0.65, radius + 0.65, d);

      float alpha = dotMask * (0.10 + 0.05 * clamp(disp.x + 0.5, 0.0, 1.0));
      vec3 dotColor = vec3(0.46, 0.48, 0.52);
      gl_FragColor = vec4(dotColor * alpha, alpha);
    }
  `;

  function compile(type, source) {
    const shader = gl.createShader(type);
    if (!shader) return null;
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      gl.deleteShader(shader);
      return null;
    }
    return shader;
  }

  const vs = compile(gl.VERTEX_SHADER, vertexSrc);
  const fs = compile(gl.FRAGMENT_SHADER, fragmentSrc);
  if (!vs || !fs) return;

  const program = gl.createProgram();
  if (!program) return;
  gl.attachShader(program, vs);
  gl.attachShader(program, fs);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return;

  const buffer = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);

  const posLoc = gl.getAttribLocation(program, 'a_pos');
  const resLoc = gl.getUniformLocation(program, 'u_resolution');
  const dprLoc = gl.getUniformLocation(program, 'u_dpr');
  const timeLoc = gl.getUniformLocation(program, 'u_time');

  gl.useProgram(program);
  gl.enableVertexAttribArray(posLoc);
  gl.vertexAttribPointer(posLoc, 2, gl.FLOAT, false, 0, 0);

  let width = 0;
  let height = 0;
  let dpr = 1;
  function resize() {
    const nextDpr = Math.min(window.devicePixelRatio || 1, 2);
    const nextW = Math.max(1, Math.floor(window.innerWidth * nextDpr));
    const nextH = Math.max(1, Math.floor(window.innerHeight * nextDpr));
    if (nextW === width && nextH === height && nextDpr === dpr) return;
    dpr = nextDpr;
    width = nextW;
    height = nextH;
    canvas.width = width;
    canvas.height = height;
    gl.viewport(0, 0, width, height);
    gl.uniform2f(resLoc, width, height);
    gl.uniform1f(dprLoc, dpr);
  }

  function renderFrame(seconds) {
    gl.uniform1f(timeLoc, seconds);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }

  resize();
  atmosphere.dataset.webgl = 'ready';

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let rafId = 0;
  let elapsedSec = 2.4;
  let lastMs = performance.now();

  function tick(now) {
    if (document.hidden || reducedMotion.matches) {
      rafId = 0;
      return;
    }
    const dt = Math.min(0.1, Math.max(0, (now - lastMs) * 0.001));
    lastMs = now;
    elapsedSec += dt;
    renderFrame(elapsedSec);
    rafId = requestAnimationFrame(tick);
  }

  function syncPlayback() {
    if (reducedMotion.matches) {
      if (rafId) {
        cancelAnimationFrame(rafId);
        rafId = 0;
      }
      renderFrame(elapsedSec);
      return;
    }
    if (!document.hidden && !rafId) {
      lastMs = performance.now();
      rafId = requestAnimationFrame(tick);
    }
  }

  window.addEventListener('resize', () => {
    resize();
    if (reducedMotion.matches) renderFrame(elapsedSec);
  }, { passive: true });

  document.addEventListener('visibilitychange', syncPlayback);
  reducedMotion.addEventListener('change', syncPlayback);
  syncPlayback();
}

initTurbulentDots();
