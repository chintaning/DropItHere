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

// Interactive Hero Preview Controls
const previewCanvas = document.getElementById('preview-canvas');
const previewButtons = Array.from(document.querySelectorAll('[data-preview]'));
const previewEmpty = document.getElementById('preview-empty');
const previewStaged = document.getElementById('preview-staged');
const previewPill = document.getElementById('preview-pill');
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
      if (previewPill) previewPill.hidden = isEmpty;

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
