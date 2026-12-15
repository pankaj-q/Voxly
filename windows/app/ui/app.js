const SOUND_PRESETS = [
  { id: "kenney:click_004", label: "Crisp Start Click (click_004)" },
  { id: "kenney:drop_002", label: "Soft Stop Drop (drop_002)" },
  { id: "kenney:confirmation_002", label: "Success Chime (confirmation_002)" },
  { id: "kenney:toggle_001", label: "Clean Switch Toggle (toggle_001)" },
  { id: "kenney:bong_001", label: "Warm Bong (bong_001)" },
  { id: "kenney:tick_001", label: "Subtle Tick (tick_001)" },
  { id: "kenney:click_003", label: "Soft Click (click_003)" },
  { id: "kenney:click_001", label: "Light Tap (click_001)" },
  { id: "kenney:error_005", label: "Alert Tone (error_005)" },
  { id: "none", label: "Silent (Off)" }
];

const HOTKEY_LABELS = {
  rightAlt: "Right Alt",
  rightCtrl: "Right Ctrl",
  ctrlSpace: "Ctrl + Space",
  altSpace: "Alt + Space",
  f9: "F9"
};

const TRIGGER_LABELS = {
  holdAndDoubleTap: "Hold & Double-Tap",
  holdOnly: "Hold Only",
  toggleTap: "Toggle Tap"
};

let currentSnapshot = null;
let latestAvailableVersion = null;

function invoke(cmd, args = {}) {
  if (window.__TAURI__ && window.__TAURI__.core && window.__TAURI__.core.invoke) {
    return window.__TAURI__.core.invoke(cmd, args);
  }
  return Promise.reject(new Error("Tauri IPC unavailable"));
}

function showToast(msg) {
  const el = document.getElementById("toastBanner");
  el.textContent = msg;
  el.classList.remove("hidden");
  setTimeout(() => el.classList.add("hidden"), 3200);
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
  selectEl.value = currentVal || "kenney:click_004";
}

function renderSnapshot(snap) {
  currentSnapshot = snap;
  const cfg = snap.config;

  document.getElementById("versionBadge").textContent = `v${snap.version}`;
  document.getElementById("updateTitle").textContent = `Installed: Voxly v${snap.version}`;
  document.getElementById("statWords").textContent = String(snap.totalWords || 0);
  document.getElementById("statMinutes").textContent = Number(snap.estimatedMinutesSaved || 0).toFixed(1);

  const dot = document.getElementById("statusDot");
  const statusText = document.getElementById("statusText");
  const recBtn = document.getElementById("toggleRecordBtn");
  dot.className = "dot";
  if (snap.phase === "listening") {
    dot.classList.add("listening");
    statusText.textContent = "Listening";
    recBtn.textContent = "Stop Dictation";
  } else if (snap.phase === "transcribing" || snap.phase === "processing") {
    dot.classList.add("busy");
    statusText.textContent = "Transcribing...";
    recBtn.textContent = "Working...";
  } else {
    statusText.textContent = "Idle";
    recBtn.textContent = "Start Dictation";
  }

  showError(snap.lastError || "");

  document.getElementById("activeHotkeyBadge").textContent = `${HOTKEY_LABELS[cfg.hotkeyPreset] || cfg.hotkeyPreset} · ${TRIGGER_LABELS[cfg.triggerMode] || cfg.triggerMode}`;
  document.getElementById("homeRemoveFillers").checked = Boolean(cfg.removeFillerWords);
  document.getElementById("homeAutoEnter").checked = Boolean(cfg.autoEnterAfterPaste);
  document.getElementById("homeRestoreClipboard").checked = Boolean(cfg.restoreClipboard);

  document.getElementById("backendSelect").value = cfg.backend;
  document.getElementById("languageSelect").value = cfg.languageCode === "hi-Latn" ? "hinglish" : cfg.languageCode;
  document.getElementById("cleanupSelect").value = cfg.cleanupMode;
  document.getElementById("cloudLlmModelInput").value = cfg.cloudLlmModel || "";
  document.getElementById("cloudLlmUrlInput").value = cfg.cloudLlmBaseUrl || "";
  document.getElementById("telemetryEnabled").checked = Boolean(cfg.telemetryEnabled);

  const micSelect = document.getElementById("micSelect");
  micSelect.innerHTML = "";
  for (const mic of snap.microphones || ["default"]) {
    const opt = document.createElement("option");
    opt.value = mic;
    opt.textContent = mic === "default" ? "System Default Microphone" : mic;
    micSelect.appendChild(opt);
  }
  micSelect.value = cfg.selectedMicName || "default";

  setKeyStatus("groqKeyStatus", "clearGroqBtn", snap.hasGroqKey);
  setKeyStatus("openAiKeyStatus", "clearOpenAiBtn", snap.hasOpenAiKey);
  setKeyStatus("cloudLlmKeyStatus", "clearCloudLlmBtn", snap.hasCloudLlmKey);

  document.getElementById("hotkeyPresetSelect").value = cfg.hotkeyPreset;
  document.getElementById("triggerModeSelect").value = cfg.triggerMode;
  document.getElementById("indicatorStyleSelect").value = cfg.indicatorStyle;
  document.getElementById("playSoundCues").checked = Boolean(cfg.playSoundCues);
  document.getElementById("uiSoundEffectsEnabled").checked = Boolean(cfg.uiSoundEffectsEnabled);

  populateSoundDropdown(document.getElementById("startSoundSelect"), cfg.startSoundName);
  populateSoundDropdown(document.getElementById("stopSoundSelect"), cfg.stopSoundName);

  renderHistory(cfg.history || []);
  renderDictionary(cfg.dictionaryEntries || []);
}

function setKeyStatus(id, clearBtnId, isSaved) {
  const el = document.getElementById(id);
  el.textContent = isSaved ? "Saved in DPAPI" : "Not set";
  el.classList.toggle("saved", Boolean(isSaved));
  const btn = document.getElementById(clearBtnId);
  if (btn) {
    btn.classList.toggle("hidden", !isSaved);
  }
}

function renderHistory(history) {
  const container = document.getElementById("historyList");
  if (!history.length) {
    container.innerHTML = '<p class="muted">No transcripts yet. Press your dictation shortcut to try it out.</p>';
    return;
  }
  container.innerHTML = "";
  for (const item of history.slice(0, 30)) {
    const row = document.createElement("div");
    row.className = "history-item";

    const body = document.createElement("div");
    const meta = document.createElement("div");
    meta.className = "history-meta";
    const dt = new Date((item.timestampUnix || 0) * 1000).toLocaleTimeString();
    meta.textContent = `${item.targetAppName || "App"} · ${item.backendName || "Voxly"} · ${item.wordCount || 0} words · ${dt}`;

    const txt = document.createElement("div");
    txt.className = "history-text";
    txt.textContent = item.finalText || item.rawText || "";

    body.appendChild(meta);
    body.appendChild(txt);

    const copyBtn = document.createElement("button");
    copyBtn.className = "btn btn-ghost btn-sm";
    copyBtn.textContent = "Copy";
    copyBtn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(item.finalText || item.rawText || "");
        showToast("Copied transcript to clipboard");
      } catch {
        showError("Clipboard write unavailable");
      }
    });

    row.appendChild(body);
    row.appendChild(copyBtn);
    container.appendChild(row);
  }
}

function renderDictionary(entries) {
  const list = document.getElementById("dictionaryList");
  if (!entries.length) {
    list.innerHTML = '<p class="muted">No dictionary entries yet.</p>';
    return;
  }
  list.innerHTML = "";
  for (const entry of entries) {
    const row = document.createElement("div");
    row.className = "dict-item";

    const label = document.createElement("div");
    const tag = entry.isSnippet ? "[Snippet] " : "";
    label.textContent = `${tag}${entry.spoken} -> ${entry.replacement}`;

    const delBtn = document.createElement("button");
    delBtn.className = "btn btn-ghost btn-sm";
    delBtn.textContent = "Remove";
    delBtn.addEventListener("click", async () => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next.dictionaryEntries = next.dictionaryEntries.filter((e) => e.id !== entry.id);
      await saveUpdatedConfig(next, "Removed entry");
    });

    row.appendChild(label);
    row.appendChild(delBtn);
    list.appendChild(row);
  }
}

async function saveUpdatedConfig(nextConfig, toastMessage = "Saved settings") {
  try {
    const snap = await invoke("save_config", { config: nextConfig });
    renderSnapshot(snap);
    if (toastMessage) showToast(toastMessage);
  } catch (err) {
    showError(String(err));
  }
}

function bindEvents() {
  document.querySelectorAll(".nav-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".nav-btn").forEach((b) => b.classList.remove("active"));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
      btn.classList.add("active");
      document.getElementById(`tab-${btn.dataset.tab}`).classList.add("active");
      if (currentSnapshot && currentSnapshot.config.uiSoundEffectsEnabled) {
        invoke("preview_sound", { soundName: "kenney:tick_001" }).catch(() => {});
      }
    });
  });

  document.getElementById("toggleRecordBtn").addEventListener("click", async () => {
    try {
      const snap = await invoke("toggle_recording");
      renderSnapshot(snap);
    } catch (err) {
      showError(String(err));
    }
  });

  ["homeRemoveFillers", "homeAutoEnter", "homeRestoreClipboard"].forEach((id) => {
    document.getElementById(id).addEventListener("change", async () => {
      if (!currentSnapshot) return;
      const next = structuredClone(currentSnapshot.config);
      next.removeFillerWords = document.getElementById("homeRemoveFillers").checked;
      next.autoEnterAfterPaste = document.getElementById("homeAutoEnter").checked;
      next.restoreClipboard = document.getElementById("homeRestoreClipboard").checked;
      await saveUpdatedConfig(next, "Updated quick controls");
    });
  });

  document.getElementById("clearHistoryBtn").addEventListener("click", async () => {
    try {
      const snap = await invoke("clear_history");
      renderSnapshot(snap);
      showToast("Cleared transcript history");
    } catch (err) {
      showError(String(err));
    }
  });

  document.getElementById("saveEngineBtn").addEventListener("click", async () => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.backend = document.getElementById("backendSelect").value;
    next.languageCode = document.getElementById("languageSelect").value;
    next.cleanupMode = document.getElementById("cleanupSelect").value;
    next.selectedMicName = document.getElementById("micSelect").value;
    next.cloudLlmModel = document.getElementById("cloudLlmModelInput").value.trim();
    next.cloudLlmBaseUrl = document.getElementById("cloudLlmUrlInput").value.trim();
    await saveUpdatedConfig(next, "Engine settings saved");
  });

  document.getElementById("saveSecretsBtn").addEventListener("click", async () => {
    try {
      const groq = document.getElementById("groqKeyInput").value.trim();
      const openai = document.getElementById("openAiKeyInput").value.trim();
      const llm = document.getElementById("cloudLlmKeyInput").value.trim();
      const snap = await invoke("save_secrets", {
        groqApiKey: groq,
        openAiApiKey: openai,
        cloudLlmApiKey: llm
      });
      document.getElementById("groqKeyInput").value = "";
      document.getElementById("openAiKeyInput").value = "";
      document.getElementById("cloudLlmKeyInput").value = "";
      renderSnapshot(snap);
      showToast("API keys encrypted and saved via DPAPI");
    } catch (err) {
      showError(String(err));
    }
  });

  [
    ["clearGroqBtn", "groq", "Groq API key cleared"],
    ["clearOpenAiBtn", "openai", "OpenAI API key cleared"],
    ["clearCloudLlmBtn", "cloudLlm", "Cloud LLM key cleared"]
  ].forEach(([btnId, provider, msg]) => {
    const el = document.getElementById(btnId);
    if (!el) return;
    el.addEventListener("click", async () => {
      try {
        const snap = await invoke("clear_secret", { provider });
        renderSnapshot(snap);
        showToast(msg);
      } catch (err) {
        showError(String(err));
      }
    });
  });

  document.getElementById("addDictBtn").addEventListener("click", async () => {
    if (!currentSnapshot) return;
    const spoken = document.getElementById("dictSpokenInput").value.trim();
    const replacement = document.getElementById("dictReplaceInput").value.trim();
    const isSnippet = document.getElementById("dictIsSnippet").checked;
    if (!spoken || !replacement) return;
    const next = structuredClone(currentSnapshot.config);
    next.dictionaryEntries.push({
      id: (crypto.randomUUID ? crypto.randomUUID() : String(Date.now())),
      spoken,
      replacement,
      isSnippet
    });
    document.getElementById("dictSpokenInput").value = "";
    document.getElementById("dictReplaceInput").value = "";
    await saveUpdatedConfig(next, "Dictionary entry added");
  });

  document.getElementById("exportBackupBtn").addEventListener("click", () => {
    if (!currentSnapshot) return;
    const exportObj = structuredClone(currentSnapshot.config);
    delete exportObj.history;
    const blob = new Blob([JSON.stringify({ schemaVersion: 1, config: exportObj }, null, 2)], {
      type: "application/json"
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "voxly-settings-backup.json";
    a.click();
    URL.revokeObjectURL(url);
    showToast("Exported settings (API keys excluded for safety)");
  });

  document.getElementById("importBackupInput").addEventListener("change", async (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file || !currentSnapshot) return;
    try {
      const text = await file.text();
      const parsed = JSON.parse(text);
      const imported = parsed.config || parsed;
      const merged = Object.assign(structuredClone(currentSnapshot.config), imported);
      await saveUpdatedConfig(merged, "Imported settings backup");
    } catch {
      showError("Invalid JSON backup file");
    } finally {
      ev.target.value = "";
    }
  });

  document.getElementById("saveShortcutsBtn").addEventListener("click", async () => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.hotkeyPreset = document.getElementById("hotkeyPresetSelect").value;
    next.triggerMode = document.getElementById("triggerModeSelect").value;
    next.indicatorStyle = document.getElementById("indicatorStyleSelect").value;
    next.playSoundCues = document.getElementById("playSoundCues").checked;
    next.uiSoundEffectsEnabled = document.getElementById("uiSoundEffectsEnabled").checked;
    next.startSoundName = document.getElementById("startSoundSelect").value;
    next.stopSoundName = document.getElementById("stopSoundSelect").value;
    await saveUpdatedConfig(next, "Shortcuts & audio saved");
  });

  document.getElementById("previewStartSoundBtn").addEventListener("click", () => {
    invoke("preview_sound", { soundName: document.getElementById("startSoundSelect").value }).catch(() => {});
  });

  document.getElementById("previewStopSoundBtn").addEventListener("click", () => {
    invoke("preview_sound", { soundName: document.getElementById("stopSoundSelect").value }).catch(() => {});
  });

  document.getElementById("telemetryEnabled").addEventListener("change", async () => {
    if (!currentSnapshot) return;
    const next = structuredClone(currentSnapshot.config);
    next.telemetryEnabled = document.getElementById("telemetryEnabled").checked;
    await saveUpdatedConfig(next, "Updated telemetry preference");
  });

  document.getElementById("checkUpdatesBtn").addEventListener("click", async () => {
    const desc = document.getElementById("updateDesc");
    const installBtn = document.getElementById("installUpdateBtn");
    const cmdLine = document.getElementById("updateCmdLine");
    desc.textContent = "Checking npm registry for latest version...";
    installBtn.classList.add("hidden");
    cmdLine.classList.add("hidden");
    try {
      const res = await invoke("check_updates");
      if (res.status === "update_available") {
        latestAvailableVersion = res.latestVersion;
        desc.textContent = `Voxly v${res.latestVersion} is available (currently v${res.currentVersion}).`;
        installBtn.classList.remove("hidden");
        if (res.installCommand) {
          cmdLine.textContent = `Or run in terminal: ${res.installCommand}`;
          cmdLine.classList.remove("hidden");
        }
      } else if (res.status === "up_to_date") {
        desc.textContent = `You are on the latest release (v${res.currentVersion}).`;
      } else {
        desc.textContent = res.message || "Update check unavailable right now.";
      }
    } catch (err) {
      desc.textContent = String(err);
    }
  });

  document.getElementById("installUpdateBtn").addEventListener("click", async () => {
    const btn = document.getElementById("installUpdateBtn");
    const desc = document.getElementById("updateDesc");
    btn.disabled = true;
    btn.textContent = "Verifying signature & installing...";
    try {
      const msg = await invoke("install_update", { version: latestAvailableVersion });
      desc.textContent = msg;
      showToast(msg);
    } catch (err) {
      showError(String(err));
      btn.disabled = false;
      btn.textContent = "Install Verified Update";
    }
  });
}

async function init() {
  bindEvents();
  try {
    const snap = await invoke("get_state");
    renderSnapshot(snap);
  } catch (err) {
    showError("Waiting for Voxly backend: " + String(err));
  }

  if (window.__TAURI__ && window.__TAURI__.event && window.__TAURI__.event.listen) {
    window.__TAURI__.event.listen("voxly://state", (event) => {
      if (event && event.payload) {
        renderSnapshot(event.payload);
      }
    });
  }
}

document.addEventListener("DOMContentLoaded", init);
