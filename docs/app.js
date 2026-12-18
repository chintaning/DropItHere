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

// Scroll-driven state sync for the sticky liquid-glass preview
const previewCanvas = document.getElementById('preview-canvas');
const previewEmpty = document.getElementById('preview-empty');
const previewStaged = document.getElementById('preview-staged');
const previewPill = document.getElementById('preview-pill');
const previewStatus = document.getElementById('preview-status');
const previewCaption = document.getElementById('preview-caption');
const previewBadge = document.getElementById('preview-badge');
const storySteps = Array.from(document.querySelectorAll('.story-step[data-tray-state]'));

function applyTrayState(state) {
  if (!previewCanvas) return;
  previewCanvas.dataset.state = state;

  const isEmptyState = state === 'empty' || state === 'anchored';
  if (previewEmpty) previewEmpty.hidden = !isEmptyState;
  if (previewStaged) previewStaged.hidden = isEmptyState;
  if (previewPill) previewPill.hidden = isEmptyState;
  if (previewStatus) previewStatus.hidden = state !== 'updated';
  if (previewBadge) previewBadge.hidden = state !== 'move';

  if (!isEmptyState && previewCaption) {
    if (state === 'move') {
      previewCaption.textContent = 'Hold \u2325 to move files';
    } else if (state === 'edge') {
      previewCaption.textContent = 'Edge peek \u00B7 Hover to open';
    } else {
      previewCaption.textContent = '3 PNGs \u00B7 4.2 MB';
    }
  }
}

if (storySteps.length > 0 && previewCanvas) {
  applyTrayState('empty');

  const visibleSteps = new Map();
  const observer = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          visibleSteps.set(entry.target, entry.intersectionRatio);
        } else {
          visibleSteps.delete(entry.target);
        }
      }

      if (visibleSteps.size === 0) return;

      // Pick the step closest to the upper-middle reading band.
      let bestStep = null;
      let bestScore = -Infinity;
      const targetBandY = window.innerHeight * 0.36;

      for (const step of visibleSteps.keys()) {
        const rect = step.getBoundingClientRect();
        const centerDist = Math.abs((rect.top + rect.bottom) * 0.5 - targetBandY);
        const score = -centerDist;
        if (score > bestScore) {
          bestScore = score;
          bestStep = step;
        }
      }

      if (bestStep) {
        for (const step of storySteps) {
          step.classList.toggle('is-active', step === bestStep);
        }
        applyTrayState(bestStep.dataset.trayState || 'empty');
      }
    },
    {
      threshold: [0.1, 0.35, 0.6, 0.85],
      rootMargin: '-14% 0px -24% 0px',
    }
  );

  for (const step of storySteps) {
    observer.observe(step);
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
