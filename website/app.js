const FALLBACK_VERSION = "1.1.3";
const RELEASES_BASE = "https://github.com/pankaj-q/Voxly/releases";

async function detectVisitorPlatform() {
  const ua = navigator.userAgent || "";
  const isWindows = /Windows/i.test(ua);
  if (isWindows) {
    let arch = "x64";
    if (navigator.userAgentData && navigator.userAgentData.getHighEntropyValues) {
      try {
        const hi = await navigator.userAgentData.getHighEntropyValues(["architecture"]);
        if (hi?.architecture === "arm") arch = "arm64";
      } catch {
        // Fallback to x64
      }
    } else if (/ARM64|WOA64/i.test(ua)) {
      arch = "arm64";
    }
    return arch === "arm64"
      ? {
          id: "win-arm64",
          filename: "Voxly-windows-arm64.zip",
          label: "Download for Windows ARM64",
        }
      : {
          id: "win-x64",
          filename: "Voxly-windows-x64.zip",
          label: "Download for Windows",
        };
  }
  return {
    id: "mac-arm64",
    filename: "Voxly-macos-arm64.tar.gz",
    label: "Download for Mac",
  };
}

async function syncLatestVersion() {
  const versionBadges = document.querySelectorAll("[data-latest-version]");
  const downloadButtons = document.querySelectorAll("[data-download-link]");
  const target = await detectVisitorPlatform();

  const applyVersion = (ver, usePinned) => {
    const assetUrl = (filename) =>
      usePinned
        ? `${RELEASES_BASE}/download/v${encodeURIComponent(ver)}/${filename}`
        : `${RELEASES_BASE}/latest/download/${filename}`;

    versionBadges.forEach((el) => {
      el.textContent = `v${ver}`;
    });
    downloadButtons.forEach((el) => {
      el.setAttribute("href", assetUrl(target.filename));
      const label = el.querySelector("[data-download-label]");
      if (label) {
        label.textContent = `${target.label} (v${ver})`;
      }
    });

    const altMap = {
      "mac-arm64": "Voxly-macos-arm64.tar.gz",
      "win-x64": "Voxly-windows-x64.zip",
      "win-arm64": "Voxly-windows-arm64.zip",
    };
    document.querySelectorAll("[data-alt-download]").forEach((el) => {
      const key = el.getAttribute("data-alt-download");
      if (key && altMap[key]) {
        el.setAttribute("href", assetUrl(altMap[key]));
      }
    });
  };

  applyVersion(FALLBACK_VERSION, false);

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 4000);
    const res = await fetch("https://registry.npmjs.org/voxly/latest", {
      signal: controller.signal,
      headers: { Accept: "application/json" },
    });
    clearTimeout(timer);
    if (!res.ok) return;
    const data = await res.json();
    if (data?.version) {
      applyVersion(data.version, true);
    }
  } catch {
    // Keep fallback
  }
}

function wireCopyButtons() {
  document.querySelectorAll("[data-copy-text]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const text = btn.getAttribute("data-copy-text") || "";
      if (!text) return;
      try {
        await navigator.clipboard.writeText(text);
        const label = btn.querySelector("[data-copy-label]");
        const prev = label ? label.textContent : btn.textContent;
        btn.classList.add("copied");
        if (label) {
          label.textContent = "Copied";
        } else {
          btn.textContent = "Copied";
        }
        setTimeout(() => {
          btn.classList.remove("copied");
          if (label) {
            label.textContent = prev;
          } else {
            btn.textContent = prev;
          }
        }, 1600);
      } catch {
        // Fallback when clipboard permission is unavailable
      }
    });
  });
}

function wireDictationAndVoiceStage() {
  const textEl = document.getElementById("demo-output");
  const appEl = document.getElementById("demo-app-name");
  const modeEl = document.getElementById("demo-mode-label");
  const hudPill = document.getElementById("demo-hud");
  const hudState = document.getElementById("demo-hud-state");
  const tabs = document.querySelectorAll("[data-demo-mode]");

  const voiceStage = document.getElementById("voice-stage");
  const voiceBtn = document.getElementById("voice-test-btn");
  const voiceTitle = document.getElementById("voice-stage-title");
  const voiceSub = document.getElementById("voice-stage-sub");
  const spectrumEl = document.getElementById("voice-spectrum");

  if (!textEl || !tabs.length) return;

  const scenarios = {
    english: {
      app: "Claude · Prompt",
      mode: "English (en)",
      text: "Summarize the authentication diff, highlight any token expiry edge cases, and wait before editing.",
    },
    hinglish: {
      app: "ChatGPT · Message",
      mode: "Hinglish (EN + Roman Hindi)",
      text: "Bhai, is signup bug ko check karo aur database schema clean rakhna — pehle plan banao phir code likho.",
    },
    developer: {
      app: "OpenCode · Terminal",
      mode: "Developer Prompt",
      text: "Refactor normalizeSpeechAudio to strip DC offset, apply an 80 Hz high-pass filter, and run VoxlySelfTest.",
    },
  };

  let timerId = null;
  let autoBurstTimer = null;
  let currentKey = "english";
  let isSpeaking = false;
  let speakStartedAt = 0;

  const spectrumBars = spectrumEl ? Array.from(spectrumEl.querySelectorAll("span")) : [];
  const reducedMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  function renderSpectrumFrame(now) {
    if (!spectrumBars.length) return;
    const t = now * 0.0045;
    const count = spectrumBars.length;
    const mid = (count - 1) / 2;

    if (isSpeaking && voiceSub && speakStartedAt > 0) {
      const elapsed = ((performance.now() - speakStartedAt) / 1000).toFixed(1);
      voiceSub.textContent = `REC ${elapsed}s · 80 Hz HPF · Release to paste`;
    }

    spectrumBars.forEach((bar, i) => {
      const dist = Math.abs(i - mid) / mid;
      const envelope = 1 - dist * 0.55;
      if (isSpeaking) {
        const wave =
          0.5 +
          0.32 * Math.sin(t * 2.4 + i * 0.65) +
          0.18 * Math.cos(t * 3.7 - i * 0.9);
        const px = Math.round(9 + wave * 25 * envelope);
        bar.style.height = `${Math.max(7, Math.min(34, px))}px`;
      } else {
        const gentle = 0.5 + 0.5 * Math.sin(t * 0.65 + i * 0.45);
        const px = Math.round(6 + gentle * 10 * envelope);
        bar.style.height = `${px}px`;
      }
    });

    if (!reducedMotion) {
      requestAnimationFrame(renderSpectrumFrame);
    }
  }

  if (spectrumBars.length && !reducedMotion) {
    requestAnimationFrame(renderSpectrumFrame);
  }

  function setSpeakingState(active, subtitleText) {
    isSpeaking = active;
    if (active) {
      speakStartedAt = performance.now();
    }
    if (voiceStage) {
      voiceStage.classList.toggle("is-recording", active);
    }
    if (voiceTitle) {
      voiceTitle.textContent = active
        ? "Listening at cursor… speak naturally"
        : "Hold or click to simulate voice capture";
    }
    if (voiceSub && subtitleText) {
      voiceSub.textContent = subtitleText;
    }
  }

  function playScenario(key, recordingDurationMs = 950) {
    const scenario = scenarios[key] || scenarios.english;
    currentKey = key;
    if (timerId) {
      clearTimeout(timerId);
      timerId = null;
    }
    if (autoBurstTimer) {
      clearTimeout(autoBurstTimer);
      autoBurstTimer = null;
    }

    tabs.forEach((tab) => {
      tab.classList.toggle("active", tab.getAttribute("data-demo-mode") === key);
    });

    if (appEl) appEl.textContent = scenario.app;
    if (modeEl) modeEl.textContent = scenario.mode;

    textEl.textContent = "";
    if (hudPill) hudPill.classList.remove("idle");
    if (hudState) hudState.textContent = "Listening…";
    setSpeakingState(true);

    const words = scenario.text.split(" ");
    let idx = 0;

    timerId = setTimeout(() => {
      setSpeakingState(false, "80 Hz HPF · Pasted cleanly without Return");
      if (hudPill) hudPill.classList.add("idle");
      if (hudState) hudState.textContent = "Pasted cleanly";

      function stepWord() {
        if (currentKey !== key) return;
        idx += 1;
        textEl.textContent = words.slice(0, idx).join(" ");
        if (idx < words.length) {
          timerId = setTimeout(stepWord, 38);
        }
      }
      stepWord();
    }, recordingDurationMs);
  }

  tabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      const mode = tab.getAttribute("data-demo-mode");
      if (mode) playScenario(mode, 900);
    });
  });

  if (voiceBtn) {
    let pressStart = 0;

    const beginCapture = (e) => {
      if (e.type === "pointerdown" && e.button !== 0) return;
      pressStart = performance.now();
      if (timerId) clearTimeout(timerId);
      if (autoBurstTimer) clearTimeout(autoBurstTimer);
      textEl.textContent = "";
      if (hudPill) hudPill.classList.remove("idle");
      if (hudState) hudState.textContent = "Listening…";
      setSpeakingState(true);
    };

    const endCapture = () => {
      if (!isSpeaking) return;
      const heldMs = performance.now() - pressStart;
      // Short click gives a 1.4s live wave simulation; press-and-hold transcribes immediately on release
      if (heldMs < 240) {
        playScenario(currentKey, 1400);
      } else {
        playScenario(currentKey, 140);
      }
    };

    voiceBtn.addEventListener("pointerdown", beginCapture);
    window.addEventListener("pointerup", endCapture);
    voiceBtn.addEventListener("keydown", (e) => {
      if ((e.key === " " || e.key === "Enter") && !e.repeat) {
        e.preventDefault();
        beginCapture(e);
      }
    });
    voiceBtn.addEventListener("keyup", (e) => {
      if (e.key === " " || e.key === "Enter") {
        e.preventDefault();
        endCapture();
      }
    });
  }

  playScenario("english", 1050);
}

function wireScrollReveals() {
  const nodes = document.querySelectorAll("[data-reveal]");
  if (!nodes.length) return;

  if (!("IntersectionObserver" in window)) {
    nodes.forEach((n) => n.classList.add("is-visible"));
    return;
  }

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add("is-visible");
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.12, rootMargin: "0px 0px -24px 0px" }
  );

  nodes.forEach((n) => observer.observe(n));
}

function wireDocsScrollSpy() {
  const links = document.querySelectorAll(".docs-sidebar a[href^='#']");
  if (!links.length) return;

  const sections = Array.from(links)
    .map((a) => document.querySelector(a.getAttribute("href")))
    .filter(Boolean);

  if (!sections.length || !("IntersectionObserver" in window)) return;

  const observer = new IntersectionObserver(
    (entries) => {
      const visible = entries
        .filter((e) => e.isIntersecting)
        .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
      if (visible.length > 0) {
        const id = `#${visible[0].target.id}`;
        links.forEach((a) => {
          a.classList.toggle("active", a.getAttribute("href") === id);
        });
      }
    },
    { rootMargin: "-90px 0px -65% 0px", threshold: 0 }
  );

  sections.forEach((s) => observer.observe(s));
}

document.addEventListener("DOMContentLoaded", () => {
  syncLatestVersion();
  wireCopyButtons();
  wireDictationAndVoiceStage();
  wireFeedbackSection();
  wireScrollReveals();
  wireDocsScrollSpy();
});

async function wireFeedbackSection() {
  const form = document.getElementById("feedback-form");
  if (!form) return;

  // Paste your free public Web3Forms access key from https://web3forms.com/ here:
  const WEB3FORMS_ACCESS_KEY = "d7b4c42c-9264-4109-b248-f8d03c9557f1";

  const tabs = form.querySelectorAll("[data-feedback-type]");
  const osSelect = document.getElementById("feedback-os");
  const titleInput = document.getElementById("feedback-title");
  const bodyInput = document.getElementById("feedback-body");
  const emailInput = document.getElementById("feedback-email");
  const botcheckInput = document.getElementById("feedback-botcheck");
  const submitBtn = document.getElementById("feedback-submit-btn");
  const githubBtn = document.getElementById("feedback-github-btn");
  const copyBtn = document.getElementById("feedback-copy-btn");
  const statusEl = document.getElementById("feedback-status");

  let activeType = "Idea";
  const detected = await detectVisitorPlatform();
  if (osSelect) {
    if (detected.id === "win-arm64") osSelect.value = "Windows 10/11 (ARM64)";
    else if (detected.id === "win-x64") osSelect.value = "Windows 10/11 (x64)";
    else osSelect.value = "macOS (Apple Silicon)";
  }

  tabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      activeType = tab.getAttribute("data-feedback-type") || "Idea";
      tabs.forEach((t) => t.classList.toggle("active", t === tab));
    });
  });

  const buildPayload = () => {
    const summary = (titleInput?.value || "").trim();
    const details = (bodyInput?.value || "").trim();
    const replyEmail = (emailInput?.value || "").trim();
    const os = osSelect?.value || "Unknown OS";
    const version = document.querySelector("[data-latest-version]")?.textContent || FALLBACK_VERSION;
    if (!summary || !details) return null;

    const fullTitle = `[${activeType}] ${summary}`;
    const fullBody = [
      `Category: ${activeType}`,
      `OS: ${os}`,
      `Voxly Version: ${version}`,
      replyEmail ? `User Email: ${replyEmail}` : null,
      "",
      details,
    ]
      .filter((line) => line !== null)
      .join("\n");

    return { fullTitle, fullBody, summary, details, replyEmail, os, version };
  };

  const setStatus = (msg, kind = "") => {
    if (!statusEl) return;
    statusEl.textContent = msg;
    statusEl.className = `feedback-status${kind ? ` ${kind}` : ""}`;
  };

  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    if (botcheckInput?.checked) return;

    const payload = buildPayload();
    if (!payload) {
      setStatus("Please fill in both a short summary and details.", "is-error");
      return;
    }

    if (!WEB3FORMS_ACCESS_KEY) {
      setStatus("Direct email endpoint isn't linked yet — click \"Post on GitHub\" or add WEB3FORMS_ACCESS_KEY in website/app.js.", "is-error");
      return;
    }

    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.textContent = "Sending…";
    }
    setStatus("Sending your feedback…");

    try {
      const res = await fetch("https://api.web3forms.com/submit", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({
          access_key: WEB3FORMS_ACCESS_KEY,
          subject: `[Voxly ${payload.version}] ${payload.fullTitle}`,
          from_name: `Voxly User (${payload.os})`,
          ...(payload.replyEmail ? { email: payload.replyEmail, replyto: payload.replyEmail } : {}),
          category: activeType,
          operating_system: payload.os,
          app_version: payload.version,
          message: payload.details,
        }),
      });

      const data = await res.json();
      if (res.ok && data?.success) {
        if (titleInput) titleInput.value = "";
        if (bodyInput) bodyInput.value = "";
        setStatus("Sent directly to our inbox. Thank you for helping make Voxly better!", "is-ok");
      } else {
        setStatus(data?.message || "Could not send right now. Try \"Post on GitHub\" or \"Copy Text\".", "is-error");
      }
    } catch {
      setStatus("Network error while sending. Try \"Post on GitHub\" or \"Copy Text\".", "is-error");
    } finally {
      if (submitBtn) {
        submitBtn.disabled = false;
        submitBtn.textContent = "Send Feedback →";
      }
    }
  });

  if (githubBtn) {
    githubBtn.addEventListener("click", () => {
      const payload = buildPayload();
      if (!payload) {
        setStatus("Write a short summary and details first to post on GitHub.", "is-error");
        return;
      }
      const url = `https://github.com/pankaj-q/Voxly/issues/new?title=${encodeURIComponent(
        payload.fullTitle
      )}&body=${encodeURIComponent(payload.fullBody)}`;
      window.open(url, "_blank", "noopener,noreferrer");
      setStatus("Opened pre-filled issue on GitHub.", "is-ok");
    });
  }

  if (copyBtn) {
    copyBtn.addEventListener("click", async () => {
      const payload = buildPayload();
      if (!payload) {
        setStatus("Write a short summary and details first to copy.", "is-error");
        return;
      }
      try {
        await navigator.clipboard.writeText(`${payload.fullTitle}\n\n${payload.fullBody}`);
        setStatus("Feedback copied to clipboard.", "is-ok");
      } catch {
        setStatus("Clipboard copy blocked by browser.", "is-error");
      }
    });
  }
}
