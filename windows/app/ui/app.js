const SOUND_PRESETS = [
  { id: "None", label: "None (Silent)" },
  { id: "kenney:click_001", label: "Kenney Click Soft" },
  { id: "kenney:click_002", label: "Kenney Click Crisp" },
  { id: "kenney:click_003", label: "Kenney Click Tap" },
  { id: "kenney:click_004", label: "Kenney Click Light" },
  { id: "kenney:tick_001", label: "Kenney Tick Soft" },
  { id: "kenney:tick_002", label: "Kenney Tick Crisp" },
  { id: "kenney:tick_004", label: "Kenney Tick Deep" },
  { id: "kenney:select_001", label: "Kenney Select Soft" },
  { id: "kenney:select_002", label: "Kenney Select Pop" },
  { id: "kenney:select_004", label: "Kenney Select Bright" },
  { id: "kenney:switch_001", label: "Kenney Switch 1" },
  { id: "kenney:switch_002", label: "Kenney Switch 2" },
  { id: "kenney:switch_003", label: "Kenney Switch 3" },
  { id: "kenney:toggle_001", label: "Kenney Toggle On" },
  { id: "kenney:toggle_002", label: "Kenney Toggle Off" },
  { id: "kenney:glass_001", label: "Kenney Glass 1" },
  { id: "kenney:glass_002", label: "Kenney Glass 2" },
  { id: "kenney:glass_004", label: "Kenney Glass 4" },
  { id: "kenney:pluck_001", label: "Kenney Pluck 1" },
  { id: "kenney:pluck_002", label: "Kenney Pluck 2" },
  { id: "kenney:confirmation_002", label: "Kenney Confirm" },
  { id: "kenney:drop_002", label: "Kenney Drop" },
  { id: "kenney:open_001", label: "Kenney Open" },
  { id: "kenney:close_001", label: "Kenney Close" },
  { id: "kenney:back_003", label: "Kenney Back" },
  { id: "kenney:maximize_004", label: "Kenney Maximize" },
  { id: "kenney:bong_001", label: "Kenney Bong" },
  { id: "kenney:error_005", label: "Kenney Alert" },
  { id: "Basso", label: "Basso" },
  { id: "Blow", label: "Blow" },
  { id: "Bottle", label: "Bottle" },
  { id: "Frog", label: "Frog" },
  { id: "Funk", label: "Funk" },
  { id: "Glass", label: "Glass" },
  { id: "Hero", label: "Hero" },
  { id: "Morse", label: "Morse" },
  { id: "Ping", label: "Ping" },
  { id: "Pop", label: "Pop" },
  { id: "Purr", label: "Purr" },
  { id: "Sosumi", label: "Sosumi" },
  { id: "Submarine", label: "Submarine" },
  { id: "Tink", label: "Tink" }
];

const HOTKEY_SHORT = {
  ctrlSpace: "Ctrl + Space",
  rightAlt: "Right Alt",
  rightCtrl: "Right Ctrl",
  altSpace: "Alt + Space",
  f9: "F9",
  f8: "F8"
};

const BACKEND_SUBTITLES = {
  localWhisper: "Private, offline local Whisper inference via whisper.cpp on Windows.",
  windowsSpeech: "Built-in Windows speech recognition (requires Windows Speech pack, no model download).",
  groq: "Ultra-fast cloud Whisper Large-v3-Turbo (~200ms latency) using your Groq API key.",
  openAI: "OpenAI cloud transcription (gpt-4o-mini-transcribe) using your OpenAI API key."
};

let currentSnapshot = null;
let latestAvailableVersion = null;
let historySearchQuery = "";

function invoke(cmd, args = {}) {
  if (window.__TAURI__?.core?.invoke) {
    return window.__TAURI__.core.invoke(cmd, args);
  }
  return Promise.reject(new Error("Tauri IPC unavailable"));
}

function showToast(msg) {
  const el = document.getElementById("toastBanner");
  el.textContent = msg;
  el.classList.remove("hidden");
  setTimeout(() => el.classList.add("hidden"), 2800);
}

function showError(msg) {
  const el = document.getElementById("errorBanner");
  if (!msg) {
    el.classList.add("hidden");
    return;
  }
  el.textContent = msg;
  el.classList.remove("hidden");
}

function populateSoundDropdown(selectEl, currentVal) {
  selectEl.innerHTML = "";
  for (const item of SOUND_PRESETS) {
    const opt = document.createElement("option");
    opt.value = item.id;
    opt.textContent = item.label;
    selectEl.appendChild(opt);
  }
  const normalized =
    currentVal === "bottle"
      ? "Bottle"
      : currentVal === "none"
        ? "None"
        : currentVal || "Bottle";
  selectEl.value = normalized;
}

function renderSidebarStatus(snap) {
  const cfg = snap.config;
  const dot = document.getElementById("modelStatusDot");
  const txt = document.getElementById("modelStatusText");
  const progWrap = document.getElementById("sidebarProgressWrap");
  const progBar = document.getElementById("sidebarProgressBar");

  dot.className = "status-dot";
  progWrap.classList.add("hidden");

  if (snap.downloadStatus?.activeModelId) {
    dot.classList.add("blue");
    txt.textContent = snap.downloadStatus.stageLabel || "Downloading model…";
    progWrap.classList.remove("hidden");
    progBar.style.width = `${Math.round((snap.downloadStatus.progress || 0) * 100)}%`;
  } else if (cfg.backend === "localWhisper") {
    const selected = (snap.models || []).find((m) => m.id === cfg.whisperModel);
    if (selected && selected.downloaded) {
      txt.textContent = `${selected.shortLabel} ready`;
    } else {
      dot.classList.add("orange");
      txt.textContent = "Model not downloaded";
    }
  } else if (cfg.backend === "windowsSpeech") {
    dot.classList.add("blue");
    txt.textContent = "Windows Speech";
  } else if (cfg.backend === "groq") {
    if (!snap.hasGroqKey) dot.classList.add("orange");
    txt.textContent = snap.hasGroqKey ? "Groq Whisper ready" : "Groq key needed";
  } else if (cfg.backend === "openAI") {
    if (!snap.hasOpenAiKey) dot.classList.add("orange");
    txt.textContent = snap.hasOpenAiKey ? "OpenAI Whisper ready" : "OpenAI key needed";
  }

  document.getElementById("sidebarHotkeyLabel").textContent = `Hotkey: ${HOTKEY_SHORT[cfg.hotkeyPreset] || cfg.hotkeyPreset}`;
}

function renderModels(snap) {
  const cfg = snap.config;
  const container = document.getElementById("modelRowsList");
  container.innerHTML = "";
  const activeDl = snap.downloadStatus?.activeModelId;

  for (const m of snap.models || []) {
    const isSelected = cfg.whisperModel === m.id;
    const isDownloading = activeDl === m.id;

    const row = document.createElement("div");
    row.className = "card model-row";
    row.addEventListener("click", async (e) => {
      if (e.target.closest("button")) return;
      const next = structuredClone(currentSnapshot.config);
      next.whisperModel = m.id;
      await autoSaveConfig(next);
    });

    const left = document.createElement("div");
    left.className = "model-left";
    const radio = document.createElement("span");
    radio.className = `radio-dot${isSelected ? " checked" : ""}`;

    const info = document.createElement("div");
    const titleRow = document.createElement("div");
    const title = document.createElement("strong");
    title.textContent = m.displayName;
    titleRow.appendChild(title);

    if (m.downloaded) {
      const b1 = document.createElement("span");
      b1.className = "pill-badge green";
      b1.textContent = "Downloaded";
      titleRow.appendChild(b1);
    }
    if (m.downloaded && isSelected) {
      const b2 = document.createElement("span");
      b2.className = "pill-badge blue";
      b2.textContent = "Active";
      titleRow.appendChild(b2);
    }

    const sub = document.createElement("div");
    sub.className = "muted";
    sub.textContent = m.description;
    info.appendChild(titleRow);
    info.appendChild(sub);

    left.appendChild(radio);
    left.appendChild(info);

    const actions = document.createElement("div");
    actions.className = "btn-row";
    if (isDownloading) {
      const pct = Math.max(2, Math.round((snap.downloadStatus.progress || 0) * 100));
      const prog = document.createElement("div");
      prog.className = "model-progress-wrap";
      prog.dataset.downloadingModel = m.id;
      const track = document.createElement("div");
      track.className = "model-progress-track";
      const bar = document.createElement("div");
      bar.className = "model-progress-bar";
      bar.id = `dl-bar-${m.id}`;
      bar.style.width = `${pct}%`;
      track.appendChild(bar);
      const lbl = document.createElement("div");
      lbl.className = "model-progress-label";
      lbl.id = `dl-label-${m.id}`;
      lbl.textContent = snap.downloadStatus.stageLabel || `${pct}%`;
      prog.appendChild(track);
      prog.appendChild(lbl);
      actions.appendChild(prog);
    } else if (m.downloaded) {
      if (!isSelected) {
        const useBtn = document.createElement("button");
        useBtn.type = "button";
        useBtn.className = "btn btn-subtle btn-sm";
        useBtn.textContent = "Load";
        useBtn.addEventListener("click", async () => {
          renderSnapshot(await invoke("select_model", { modelId: m.id }));
        });
        actions.appendChild(useBtn);
      }
      const delBtn = document.createElement("button");
      delBtn.type = "button";
      delBtn.className = "btn btn-subtle btn-sm";
      delBtn.textContent = "🗑";
      delBtn.title = "Delete downloaded model";
      delBtn.addEventListener("click", async () => {
        renderSnapshot(await invoke("delete_model", { modelId: m.id }));
        showToast(`Removed ${m.shortLabel}`);
      });
      actions.appendChild(delBtn);
    } else {
      const dlBtn = document.createElement("button");
      dlBtn.type = "button";
      dlBtn.className = "btn btn-blue btn-sm";
      dlBtn.textContent = activeDl ? "Wait…" : "Download";
      dlBtn.disabled = Boolean(activeDl);
      dlBtn.addEventListener("click", () => startModelDownload(m.id, m.shortLabel));
      actions.appendChild(dlBtn);
    }

    row.appendChild(left);
    row.appendChild(actions);
    container.appendChild(row);
  }
}

function renderHistory(snap) {
  const list = document.getElementById("historyList");
  const history = snap.config.history || [];
  document.getElementById("clearHistoryBtn").classList.toggle("hidden", history.length === 0);

  const q = historySearchQuery.trim().toLowerCase();
  const filtered = history.filter(
    (h) =>
      !q ||
      (h.finalText || "").toLowerCase().includes(q) ||
      (h.targetAppName || "").toLowerCase().includes(q)
  );

  if (!filtered.length) {
    const empty = document.createElement("div");
    empty.className = "card";
    empty.innerHTML = `<p class="muted">${history.length ? "No matching transcripts." : `No dictations yet — hold ${HOTKEY_SHORT[snap.config.hotkeyPreset] || snap.config.hotkeyPreset} anywhere to try!`}</p>`;
    list.innerHTML = "";
    list.appendChild(empty);
    return;
  }

  list.innerHTML = "";
  for (const item of filtered.slice(0, 40)) {
    const card = document.createElement("div");
    card.className = "card";

    const top = document.createElement("div");
    top.className = "row-between";
    const meta = document.createElement("div");
    meta.className = "muted";
    const dt = new Date((item.timestampUnix || 0) * 1000).toLocaleTimeString();
    meta.textContent = `${item.targetAppName || "App"} • ${item.durationSeconds.toFixed(1)}s • ${item.wordCount || 0} words • ${dt}`;

    const copyBtn = document.createElement("button");
    copyBtn.type = "button";
    copyBtn.className = "btn btn-subtle btn-xs";
    copyBtn.textContent = "Copy";
    copyBtn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(item.finalText || item.rawText || "");
        copyBtn.textContent = "Copied ✓";
        setTimeout(() => (copyBtn.textContent = "Copy"), 1300);
      } catch {
        showError("Clipboard copy unavailable");
      }
    });

    top.appendChild(meta);
    top.appendChild(copyBtn);

    const txt = document.createElement("div");
    txt.className = "history-text";
    txt.textContent = item.finalText || item.rawText || "";

    card.appendChild(top);
    card.appendChild(txt);
    list.appendChild(card);
  }
}

function renderDictionary(entries) {
  const list = document.getElementById("dictionaryList");
  list.innerHTML = "";
  if (!entries.length) {
    list.innerHTML = '<div class="card"><p class="muted">No custom dictionary entries yet.</p></div>';
    return;
  }
  for (const entry of entries) {
    const row = document.createElement("div");
    row.className = "card row-between";

    const left = document.createElement("div");
    const tag = document.createElement("span");
    tag.className = `pill-badge ${entry.isSnippet ? "blue" : "green"}`;
    tag.textContent = entry.isSnippet ? "SNIPPET" : "WORD";
    tag.style.marginLeft = "0";
    tag.style.marginRight = "8px";

    const txt = document.createElement("span");
    txt.textContent = `${entry.spoken} → ${entry.replacement}`;
    left.appendChild(tag);
    left.appendChild(txt);

    const delBtn = document.createElement("button");
    delBtn.type = "button";
    delBtn.className = "btn btn-subtle btn-sm";
    delBtn.textContent = "🗑";
    delBtn.addEventListener("click", async () => {
      const next = structuredClone(currentSnapshot.config);
      next.dictionaryEntries = next.dictionaryEntries.filter((e) => e.id !== entry.id);
      await autoSaveConfig(next);
    });

    row.appendChild(left);
    row.appendChild(delBtn);
    list.appendChild(row);
  }
}

function renderPermissions(snap) {
  const perm = snap.permissions || {};
  const micOk = perm.microphoneAllowed !== false;
  const hookOk = perm.hotkeyHookActive !== false;

  document.getElementById("permWarnDot").classList.toggle("hidden", micOk && hookOk);
  document.getElementById("homePermissionAlert").classList.toggle("hidden", micOk && hookOk);

  const micBadge = document.getElementById("permMicBadge");
  micBadge.textContent = micOk ? "Granted" : "Blocked / No Mic";
  micBadge.className = `status-pill-badge ${micOk ? "granted" : "warn"}`;

  const hookBadge = document.getElementById("permHookBadge");
  hookBadge.textContent = hookOk ? "Active" : "Waiting";
  hookBadge.className = `status-pill-badge ${hookOk ? "granted" : "warn"}`;

  document.getElementById("permSummaryLine").textContent =
    `Running from: ${perm.runningExePath || "Voxly.exe"}. Global Hotkey Hook: ${hookOk ? "Active" : "Needs Refresh"}.`;
}

function renderSnapshot(snap) {
  currentSnapshot = snap;
  const cfg = snap.config;

  document.getElementById("versionBadge").textContent = `Voice Flow • v${snap.version}`;
  document.getElementById("statWords").textContent = String(snap.totalWords || 0);
  document.getElementById("statCount").textContent = String((cfg.history || []).length);
  document.getElementById("statMinutes").textContent = `${Number(snap.estimatedMinutesSaved || 0).toFixed(1)} min`;

  const hotkeyLabel = HOTKEY_SHORT[cfg.hotkeyPreset] || cfg.hotkeyPreset;
  document.getElementById("homeHotkeyHint").innerHTML =
    `Hold <strong>${hotkeyLabel}</strong> to dictate and release to paste. Double-tap to lock hands-free mode.`;

  const recBtn = document.getElementById("toggleRecordBtn");
  const isListening = snap.phase && snap.phase.startsWith("listening");
  recBtn.classList.toggle("recording", isListening);
  recBtn.textContent = isListening ? "Stop Dictation" : snap.phase === "transcribing" ? "Transcribing…" : "Start Dictation";

  showError(snap.lastError || "");
  renderSidebarStatus(snap);
  renderPermissions(snap);

  // Home model download prompt banner (stays visible with live progress while downloading)
  const selectedModel = (snap.models || []).find((m) => m.id === cfg.whisperModel);
  const isDownloadingActive = Boolean(snap.downloadStatus?.activeModelId);
  const needsModel = cfg.backend === "localWhisper" && selectedModel && !selectedModel.downloaded;
  document.getElementById("homeModelAlert").classList.toggle("hidden", !(needsModel || isDownloadingActive));
  if (isDownloadingActive) {
    const dlId = snap.downloadStatus.activeModelId;
    const dlModel = (snap.models || []).find((m) => m.id === dlId);
    const pct = Math.max(2, Math.round((snap.downloadStatus.progress || 0) * 100));
    document.getElementById("homeModelAlertTitle").textContent = `Downloading ${dlModel?.shortLabel || dlId}…`;
    document.getElementById("homeModelProgressWrap").classList.remove("hidden");
    document.getElementById("homeModelProgressBar").style.width = `${pct}%`;
    document.getElementById("homeModelProgressLabel").textContent = snap.downloadStatus.stageLabel || `${pct}%`;
    const homeBtn = document.getElementById("homeDownloadModelBtn");
    homeBtn.disabled = true;
    homeBtn.textContent = `${pct}%`;
  } else {
    document.getElementById("homeModelProgressWrap").classList.add("hidden");
    const homeBtn = document.getElementById("homeDownloadModelBtn");
    homeBtn.disabled = false;
    homeBtn.textContent = "Download Now";
    if (selectedModel) {
      document.getElementById("homeModelAlertTitle").textContent = `Download local Whisper model (${selectedModel.shortLabel})`;
    }
  }

  // Segmented backend
  document.querySelectorAll("#backendSegmented .seg-btn").forEach((btn) => {
    btn.classList.toggle("active", btn.dataset.backend === cfg.backend);
  });
  document.getElementById("backendSubtitle").textContent = BACKEND_SUBTITLES[cfg.backend] || "";
  document.getElementById("localModelsSection").classList.toggle("hidden", cfg.backend !== "localWhisper");
  document.getElementById("groqKeyCard").classList.toggle("hidden", cfg.backend !== "groq");
  document.getElementById("openAiKeyCard").classList.toggle("hidden", cfg.backend !== "openAI");

  const normLang = cfg.languageCode === "hi-Latn" ? "hinglish" : cfg.languageCode;
  document.getElementById("languageSelect").value = normLang;
  const engOnlyLocal = cfg.backend === "localWhisper" && selectedModel && !selectedModel.isMultilingual;
  document.getElementById("hinglishModelHint").classList.toggle("hidden", !(normLang === "hinglish" && engOnlyLocal));

  // Keys
  setKeyBadge("groqKeyStatus", "clearGroqBtn", snap.hasGroqKey);
  setKeyBadge("openAiKeyStatus", "clearOpenAiBtn", snap.hasOpenAiKey);
  setKeyBadge(null, "clearCloudLlmBtn", snap.hasCloudLlmKey);

  // Cleanup radio rows
  document.querySelectorAll("#cleanupModeList .radio-row").forEach((el) => {
    el.classList.toggle("selected", el.dataset.cleanup === cfg.cleanupMode);
  });
  document.getElementById("removeFillerToggle").checked = Boolean(cfg.removeFillerWords);
  document.getElementById("cloudLlmSettingsCard").classList.toggle("hidden", cfg.cleanupMode !== "cloudLLM");
  document.getElementById("cloudLlmUrlInput").value = cfg.cloudLlmBaseUrl || "";
  document.getElementById("cloudLlmModelInput").value = cfg.cloudLlmModel || "";

  // Shortcuts & Audio
  document.getElementById("hotkeyPresetSelect").value = cfg.hotkeyPreset;
  document.getElementById("triggerModeSelect").value = cfg.triggerMode;
  document.getElementById("indicatorStyleSelect").value = cfg.indicatorStyle;
  document.getElementById("uiSoundEffectsEnabled").checked = Boolean(cfg.uiSoundEffectsEnabled);
  document.getElementById("playSoundCues").checked = Boolean(cfg.playSoundCues);
  document.getElementById("soundCuesGroup").classList.toggle("hidden", !cfg.playSoundCues);
  document.getElementById("restoreClipboardToggle").checked = Boolean(cfg.restoreClipboard);
  document.getElementById("autoEnterToggle").checked = Boolean(cfg.autoEnterAfterPaste);
  document.getElementById("telemetryEnabledToggle").checked = Boolean(cfg.telemetryEnabled);

  const micSelect = document.getElementById("micSelect");
  micSelect.innerHTML = "";
  for (const mic of snap.microphones || ["default"]) {
    const opt = document.createElement("option");
    opt.value = mic;
    opt.textContent = mic === "default" ? "System Default Microphone" : mic;
    micSelect.appendChild(opt);
  }
  micSelect.value = cfg.selectedMicName || "default";

  populateSoundDropdown(document.getElementById("startSoundSelect"), cfg.startSoundName);
  populateSoundDropdown(document.getElementById("stopSoundSelect"), cfg.stopSoundName);

  renderModels(snap);
  renderHistory(snap);
  renderDictionary(cfg.dictionaryEntries || []);
}

function setKeyBadge(statusId, clearId, isSaved) {
  if (statusId) {
    const el = document.getElementById(statusId);
    el.textContent = isSaved ? "Saved in DPAPI" : "Not set";
    el.className = `pill-badge${isSaved ? " green" : ""}`;
  }
  const clr = document.getElementById(clearId);
  if (clr) clr.classList.toggle("hidden", !isSaved);
}

async function startModelDownload(modelId, shortLabel) {
  if (!currentSnapshot || currentSnapshot.downloadStatus?.activeModelId) return;
  showError("");
  currentSnapshot.downloadStatus = {
    activeModelId: modelId,
    progress: 0.02,
    stageLabel: `Starting ${shortLabel || modelId} download…`
  };
  renderSnapshot(currentSnapshot);
  try {
    const updated = await invoke("download_model", { modelId });
    renderSnapshot(updated);
    showToast(`${shortLabel || modelId} downloaded & ready`);
  } catch (err) {
    if (currentSnapshot) {
      currentSnapshot.downloadStatus = { activeModelId: null, progress: 0, stageLabel: "" };
      renderSnapshot(currentSnapshot);
    }
    showError(String(err));
  }
}

function updateDownloadProgressUI(dlStatus) {
  if (!currentSnapshot || !dlStatus) return;
  currentSnapshot.downloadStatus = dlStatus;
  renderSidebarStatus(currentSnapshot);

  const id = dlStatus.activeModelId;
  const pct = Math.max(2, Math.round((dlStatus.progress || 0) * 100));
  const homeBar = document.getElementById("homeModelProgressBar");
  const homeLbl = document.getElementById("homeModelProgressLabel");
  const homeBtn = document.getElementById("homeDownloadModelBtn");
  if (id) {
    document.getElementById("homeModelAlert")?.classList.remove("hidden");
    document.getElementById("homeModelProgressWrap")?.classList.remove("hidden");
    if (homeBar) homeBar.style.width = `${pct}%`;
    if (homeLbl) homeLbl.textContent = dlStatus.stageLabel || `${pct}%`;
    if (homeBtn) {
      homeBtn.disabled = true;
      homeBtn.textContent = `${pct}%`;
    }
    const rowBar = document.getElementById(`dl-bar-${id}`);
    const rowLbl = document.getElementById(`dl-label-${id}`);
    if (rowBar && rowLbl) {
      rowBar.style.width = `${pct}%`;
      rowLbl.textContent = dlStatus.stageLabel || `${pct}%`;
    } else {
      renderModels(currentSnapshot);
    }
  }
}

async function autoSaveConfig(nextConfig) {
  try {
    const snap = await invoke("save_config", { config: nextConfig });
    renderSnapshot(snap);
  } catch (err) {
    showError(String(err));
  }
}

function switchTab(tabId) {
  document.querySelectorAll(".nav-btn").forEach((b) => b.classList.toggle("active", b.dataset.tab === tabId));
  document.querySelectorAll(".tab-panel").forEach((p) => p.classList.toggle("active", p.id === `tab-${tabId}`));
}

function bindEvents() {
  document.querySelectorAll(".nav-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      switchTab(btn.dataset.tab);
      if (currentSnapshot?.config?.uiSoundEffectsEnabled) {
        invoke("preview_sound", { soundName: "kenney:tick_001" }).catch(() => {});
      }
    });
  });

  document.getElementById("fixPermissionsBtn").addEventListener("click", () => switchTab("permissions"));
  document.getElementById("homeDownloadModelBtn").addEventListener("click", () => {
    if (!currentSnapshot) return;
    const id = currentSnapshot.config.whisperModel;
    const m = (currentSnapshot.models || []).find((x) => x.id === id);
    startModelDownload(id, m?.shortLabel || id);
  });

  document.getElementById("toggleRecordBtn").addEventListener("click", async () => {
    renderSnapshot(await invoke("toggle_recording"));
  });

  document.getElementById("historySearchInput").addEventListener("input", (e) => {
    historySearchQuery = e.target.value || "";
    if (currentSnapshot) renderHistory(currentSnapshot);
  });

  document.getElementById("clearHistoryBtn").addEventListener("click", async () => {
    renderSnapshot(await invoke("clear_history"));
  });

  // Backend segmented instant switch
  document.querySelectorAll("#backendSegmented .seg-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next.backend = btn.dataset.backend;
      await autoSaveConfig(next);
    });
  });

  document.getElementById("languageSelect").addEventListener("change", async (e) => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.languageCode = e.target.value;
    await autoSaveConfig(next);
  });

  document.getElementById("switchSmallMultiBtn").addEventListener("click", () => {
    startModelDownload("small", "Small Multi");
  });

  document.querySelectorAll("#cleanupModeList .radio-row").forEach((row) => {
    row.addEventListener("click", async () => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next.cleanupMode = row.dataset.cleanup;
      await autoSaveConfig(next);
    });
  });

  const bindToggle = (id, key) => {
    document.getElementById(id).addEventListener("change", async (e) => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next[key] = e.target.checked;
      await autoSaveConfig(next);
    });
  };
  bindToggle("removeFillerToggle", "removeFillerWords");
  bindToggle("uiSoundEffectsEnabled", "uiSoundEffectsEnabled");
  bindToggle("playSoundCues", "playSoundCues");
  bindToggle("restoreClipboardToggle", "restoreClipboard");
  bindToggle("autoEnterToggle", "autoEnterAfterPaste");
  bindToggle("telemetryEnabledToggle", "telemetryEnabled");

  const bindSelect = (id, key, toastLabel) => {
    document.getElementById(id).addEventListener("change", async (e) => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next[key] = e.target.value;
      await autoSaveConfig(next);
      if (toastLabel) {
        const label = e.target.options?.[e.target.selectedIndex]?.text || e.target.value;
        showToast(`${toastLabel}: ${label}`);
      }
    });
  };
  bindSelect("hotkeyPresetSelect", "hotkeyPreset", "Hotkey active");
  bindSelect("triggerModeSelect", "triggerMode", "Trigger mode");
  bindSelect("micSelect", "selectedMicName");
  bindSelect("indicatorStyleSelect", "indicatorStyle");

  document.getElementById("startSoundSelect").addEventListener("change", async (e) => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.startSoundName = e.target.value;
    await autoSaveConfig(next);
    invoke("preview_sound", { soundName: e.target.value }).catch(() => {});
  });

  document.getElementById("stopSoundSelect").addEventListener("change", async (e) => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.stopSoundName = e.target.value;
    await autoSaveConfig(next);
    invoke("preview_sound", { soundName: e.target.value }).catch(() => {});
  });

  document.getElementById("previewStartSoundBtn").addEventListener("click", () => {
    invoke("preview_sound", { soundName: document.getElementById("startSoundSelect").value }).catch(() => {});
  });
  document.getElementById("previewStopSoundBtn").addEventListener("click", () => {
    invoke("preview_sound", { soundName: document.getElementById("stopSoundSelect").value }).catch(() => {});
  });
  document.getElementById("refreshMicsBtn").addEventListener("click", async () => {
    renderSnapshot(await invoke("get_state"));
  });

  // Keys save & clear
  document.getElementById("saveGroqKeyBtn").addEventListener("click", async () => {
    const val = document.getElementById("groqKeyInput").value.trim();
    if (!val) return;
    renderSnapshot(await invoke("save_secrets", { groqApiKey: val, openAiApiKey: "", cloudLlmApiKey: "" }));
    document.getElementById("groqKeyInput").value = "";
    showToast("Groq API key encrypted via DPAPI");
  });

  document.getElementById("saveOpenAiKeyBtn").addEventListener("click", async () => {
    const val = document.getElementById("openAiKeyInput").value.trim();
    if (!val) return;
    renderSnapshot(await invoke("save_secrets", { groqApiKey: "", openAiApiKey: val, cloudLlmApiKey: "" }));
    document.getElementById("openAiKeyInput").value = "";
    showToast("OpenAI API key encrypted via DPAPI");
  });

  document.getElementById("saveCloudLlmBtn").addEventListener("click", async () => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.cloudLlmBaseUrl = document.getElementById("cloudLlmUrlInput").value.trim();
    next.cloudLlmModel = document.getElementById("cloudLlmModelInput").value.trim();
    await autoSaveConfig(next);
    const key = document.getElementById("cloudLlmKeyInput").value.trim();
    if (key) {
      renderSnapshot(await invoke("save_secrets", { groqApiKey: "", openAiApiKey: "", cloudLlmApiKey: key }));
      document.getElementById("cloudLlmKeyInput").value = "";
    }
    showToast("Cloud LLM settings saved");
  });

  [
    ["clearGroqBtn", "groq", "Groq API key cleared"],
    ["clearOpenAiBtn", "openai", "OpenAI API key cleared"],
    ["clearCloudLlmBtn", "cloudLlm", "Cloud LLM key cleared"]
  ].forEach(([btnId, provider, msg]) => {
    document.getElementById(btnId).addEventListener("click", async () => {
      renderSnapshot(await invoke("clear_secret", { provider }));
      showToast(msg);
    });
  });

  // Dictionary
  document.getElementById("addDictBtn").addEventListener("click", async () => {
    if (!currentSnapshot) return;
    const spoken = document.getElementById("dictSpokenInput").value.trim();
    const replacement = document.getElementById("dictReplaceInput").value.trim();
    const isSnippet = document.getElementById("dictIsSnippet").checked;
    if (!spoken || !replacement) return;
    const next = structuredClone(currentSnapshot.config);
    next.dictionaryEntries.unshift({
      id: crypto.randomUUID ? crypto.randomUUID() : String(Date.now()),
      spoken,
      replacement,
      isSnippet
    });
    document.getElementById("dictSpokenInput").value = "";
    document.getElementById("dictReplaceInput").value = "";
    document.getElementById("dictIsSnippet").checked = false;
    await autoSaveConfig(next);
  });

  document.getElementById("exportBackupBtn").addEventListener("click", () => {
    if (!currentSnapshot) return;
    const exportObj = structuredClone(currentSnapshot.config);
    delete exportObj.history;
    const blob = new Blob([JSON.stringify({ schemaVersion: 1, config: exportObj }, null, 2)], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "voxly-settings-backup.json";
    a.click();
    URL.revokeObjectURL(url);
  });

  document.getElementById("importBackupInput").addEventListener("change", async (ev) => {
    const file = ev.target.files?.[0];
    if (!file || !currentSnapshot) return;
    try {
      const parsed = JSON.parse(await file.text());
      await autoSaveConfig(Object.assign(structuredClone(currentSnapshot.config), parsed.config || parsed));
      showToast("Imported settings backup");
    } catch {
      showError("Invalid backup JSON");
    } finally {
      ev.target.value = "";
    }
  });

  // Permissions actions
  document.getElementById("openMicSettingsBtn").addEventListener("click", () => {
    invoke("open_windows_settings", { uri: "ms-settings:privacy-microphone" }).catch((e) => showError(String(e)));
  });
  document.getElementById("openSpeechSettingsBtn").addEventListener("click", () => {
    invoke("open_windows_settings", { uri: "ms-settings:speech" }).catch((e) => showError(String(e)));
  });
  document.getElementById("revealExeBtn").addEventListener("click", () => {
    invoke("reveal_app_in_explorer").catch((e) => showError(String(e)));
  });
  document.getElementById("refreshPermBtn").addEventListener("click", async () => {
    renderSnapshot(await invoke("refresh_permissions"));
  });
  document.getElementById("rehookBtn").addEventListener("click", async () => {
    renderSnapshot(await invoke("refresh_permissions"));
    showToast("Restarted Windows global hotkey hook");
  });
  document.getElementById("restartAppBtn").addEventListener("click", () => {
    invoke("restart_app").catch((e) => showError(String(e)));
  });

  // Sidebar Updates
  document.getElementById("checkUpdatesBtn").addEventListener("click", async () => {
    const msgEl = document.getElementById("updateStatusMsg");
    const installBtn = document.getElementById("installUpdateBtn");
    msgEl.className = "sidebar-update-msg";
    msgEl.textContent = "Checking…";
    msgEl.classList.remove("hidden");
    installBtn.classList.add("hidden");
    try {
      const res = await invoke("check_updates");
      if (res.status === "update_available") {
        latestAvailableVersion = res.latestVersion;
        msgEl.className = "sidebar-update-msg warn";
        msgEl.textContent = `v${res.latestVersion} ready to install`;
        installBtn.classList.remove("hidden");
      } else if (res.status === "up_to_date") {
        msgEl.textContent = `Up to date (v${res.currentVersion})`;
      } else {
        msgEl.className = "sidebar-update-msg err";
        msgEl.textContent = res.message || "Update check unavailable";
      }
    } catch (err) {
      msgEl.className = "sidebar-update-msg err";
      msgEl.textContent = String(err);
    }
  });

  document.getElementById("installUpdateBtn").addEventListener("click", async () => {
    const btn = document.getElementById("installUpdateBtn");
    const msgEl = document.getElementById("updateStatusMsg");
    btn.disabled = true;
    msgEl.textContent = `Installing v${latestAvailableVersion}…`;
    try {
      await invoke("install_update", { version: latestAvailableVersion });
    } catch (err) {
      showError(String(err));
      btn.disabled = false;
    }
  });
}

async function init() {
  bindEvents();
  try {
    renderSnapshot(await invoke("get_state"));
  } catch (err) {
    showError("Waiting for Voxly backend: " + String(err));
  }

  if (window.__TAURI__?.event?.listen) {
    window.__TAURI__.event.listen("voxly://state", (event) => {
      if (event?.payload) renderSnapshot(event.payload);
    });
    window.__TAURI__.event.listen("voxly://download-progress", (event) => {
      if (event?.payload) updateDownloadProgressUI(event.payload);
    });
  }
}

document.addEventListener("DOMContentLoaded", init);
