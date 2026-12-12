import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case engine = "Engine & Models"
    case dictionary = "Dictionary & Snippets"
    case shortcuts = "Shortcuts & Audio"
    case permissions = "Permissions"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "waveform.circle.fill"
        case .engine: return "cpu"
        case .dictionary: return "text.book.closed"
        case .shortcuts: return "keyboard"
        case .permissions: return "lock.shield"
        }
    }
}

@MainActor
@Observable
final class MainWindowViewModel {
    var selectedTab: SidebarTab = .home
    var searchQuery = ""
    var newSpoken = ""
    var newReplacement = ""
    var newIsSnippet = false
    var copiedRecordID: UUID?
    var showCustomUISounds = false
    var isCheckingUpdates = false
    var isUpdatingApp = false
    var updateCheckStatus: AppVersion.UpdateCheckResult?
    var updateErrorMessage: String?
    var copiedUpdateCommand = false
}

struct MainWindowView: View {
    let coordinator: FlowCoordinator
    let viewModel: MainWindowViewModel

    private var settings: AppSettings { coordinator.settings }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.14, green: 0.16, blue: 0.28), Color(red: 0.25, green: 0.20, blue: 0.45)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 32, height: 32)
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Voxly")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Voice Flow • v\(AppVersion.current)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 12)

                List(SidebarTab.allCases, selection: Binding(
                    get: { viewModel.selectedTab },
                    set: { newTab in
                        if newTab != viewModel.selectedTab {
                            SoundEffectManager.shared.play(.tabSwitch)
                        }
                        viewModel.selectedTab = newTab
                    }
                )) { tab in
                    Label {
                        HStack {
                            Text(tab.rawValue)
                            Spacer()
                            if tab == .permissions && (!coordinator.permissions.status.microphone || !coordinator.permissions.status.accessibility) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 7, height: 7)
                            }
                        }
                    } icon: {
                        Image(systemName: tab.icon)
                    }
                    .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    modelStatusPill
                    Text("Hotkey: \(settings.hotkeyPreset.shortBadge)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Divider()
                        .padding(.vertical, 2)

                    HStack(spacing: 8) {
                        Button {
                            SoundEffectManager.shared.play(.refreshAction)
                            viewModel.isCheckingUpdates = true
                            viewModel.updateErrorMessage = nil
                            viewModel.copiedUpdateCommand = false
                            Task {
                                let res = await AppVersion.checkLatestNpmVersion()
                                await MainActor.run {
                                    viewModel.updateCheckStatus = res
                                    viewModel.isCheckingUpdates = false
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if viewModel.isCheckingUpdates {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text(viewModel.isCheckingUpdates ? "Checking…" : "Check Updates")
                            }
                            .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .disabled(viewModel.isCheckingUpdates || viewModel.isUpdatingApp)

                        if case .updateAvailable(let info) = viewModel.updateCheckStatus {
                            Spacer(minLength: 2)
                            Button {
                                SoundEffectManager.shared.play(.addOrSuccess)
                                viewModel.isUpdatingApp = true
                                viewModel.updateErrorMessage = nil
                                Task {
                                    do {
                                        try await AppVersion.installUpdateAndRelaunch(info)
                                    } catch {
                                        await MainActor.run {
                                            viewModel.isUpdatingApp = false
                                            viewModel.updateErrorMessage = error.localizedDescription
                                            SoundEffectManager.shared.play(.errorAlert)
                                        }
                                    }
                                }
                            } label: {
                                if viewModel.isUpdatingApp {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("Update")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(viewModel.isUpdatingApp)
                            .help("Install v\(info.version) and relaunch Voxly")
                        }
                    }

                    if let status = viewModel.updateCheckStatus {
                        switch status {
                        case .upToDate(let ver):
                            Text("Up to date (v\(ver))")
                                .font(.system(size: 10))
                                .foregroundStyle(.green)
                        case .updateAvailable(let info):
                            HStack(spacing: 6) {
                                Text(
                                    viewModel.isUpdatingApp
                                        ? "Installing v\(info.version)…"
                                        : "v\(info.version) ready to install"
                                )
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.orange)
                                Spacer()
                                Button {
                                    SoundEffectManager.shared.play(.copyItem)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(info.installCommand, forType: .string)
                                    viewModel.copiedUpdateCommand = true
                                } label: {
                                    Image(systemName: viewModel.copiedUpdateCommand ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.borderless)
                                .help("Copy npm command: \(info.installCommand)")
                            }
                            if let err = viewModel.updateErrorMessage {
                                Text(err)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.red)
                                    .lineLimit(2)
                            }
                        case .unavailable(let msg):
                            Text(msg)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 245)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch viewModel.selectedTab {
                    case .home:
                        homeSection
                    case .engine:
                        engineSection
                    case .dictionary:
                        dictionarySection
                    case .shortcuts:
                        shortcutsSection
                    case .permissions:
                        permissionsSection
                    }
                }
                .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 780, minHeight: 540)
        .onAppear {
            coordinator.permissions.refresh()
            coordinator.refreshMicrophones()
        }
    }

    @ViewBuilder
    private var modelStatusPill: some View {
        switch settings.backend {
        case .whisperKit:
            switch coordinator.transcriptionService.whisperStatus {
            case .idle:
                let cached = coordinator.transcriptionService.isModelCachedLocally(
                    settings.whisperModel,
                    modelsDir: settings.modelsDirectoryURL
                )
                HStack(spacing: 6) {
                    Circle().fill(cached ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(cached ? "\(settings.whisperModel.shortLabel) cached" : "Model not downloaded")
                        .font(.system(size: 11, weight: .medium))
                }
            case .downloading(let progress):
                HStack(spacing: 6) {
                    ProgressView(value: progress).frame(width: 60)
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                }
            case .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading model…")
                        .font(.system(size: 11))
                }
            case .ready(let variant):
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text("\(variant.shortLabel) ready")
                        .font(.system(size: 11, weight: .medium))
                }
            case .failed:
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("Model load failed")
                        .font(.system(size: 11, weight: .medium))
                }
            }
        default:
            HStack(spacing: 6) {
                Circle().fill(Color.blue).frame(width: 7, height: 7)
                Text(settings.backend.displayName)
                    .font(.system(size: 11, weight: .medium))
            }
        }
    }

    // MARK: - Home

    private var homeSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !coordinator.permissions.status.microphone || !coordinator.permissions.status.accessibility {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Permissions needed for full dictation")
                            .font(.headline)
                        Text("Grant Microphone and Accessibility so Voxly can record and auto-paste into any app.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Fix Permissions") {
                        SoundEffectManager.shared.play(.buttonTap)
                        viewModel.selectedTab = .permissions
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                )
            }

            if settings.backend == .whisperKit,
               !coordinator.transcriptionService.isModelCachedLocally(settings.whisperModel, modelsDir: settings.modelsDirectoryURL),
               case .idle = coordinator.transcriptionService.whisperStatus {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download local Whisper model (\(settings.whisperModel.shortLabel))")
                            .font(.headline)
                        Text("One-time download for private, offline transcription on your Mac.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Download Now") {
                        SoundEffectManager.shared.play(.addOrSuccess)
                        coordinator.transcriptionService.prepareWhisperModel(
                            settings.whisperModel,
                            modelsDir: settings.modelsDirectoryURL
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.blue.opacity(0.3), lineWidth: 1)
                )
            }

            // Hero card
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Speak naturally inside any app")
                        .font(.title2.bold())
                    Text("Hold **\(settings.hotkeyPreset.displayName)** to dictate and release to paste. Double-tap to lock hands-free mode.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    SoundEffectManager.shared.play(.buttonTap)
                    coordinator.toggleManualRecording()
                } label: {
                    Label(
                        coordinator.phase.isActive ? "Stop Dictation" : "Start Dictation",
                        systemImage: coordinator.phase.isActive ? "stop.fill" : "mic.fill"
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(coordinator.phase.isActive ? .red : .accentColor)
            }
            .padding(18)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))

            // Stats row
            HStack(spacing: 14) {
                statCard(title: "Words Dictated", value: "\(settings.totalWordsDictated)", icon: "text.word.spacing")
                statCard(title: "Dictations", value: "\(settings.history.count)", icon: "mic.badge.plus")
                statCard(
                    title: "Est. Time Saved",
                    value: String(format: "%.1f min", settings.estimatedMinutesSaved),
                    icon: "clock.arrow.circlepath"
                )
            }

            // Recent transcripts
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Transcripts")
                        .font(.headline)
                    Spacer()
                    TextField("Search history…", text: Binding(
                        get: { viewModel.searchQuery },
                        set: { viewModel.searchQuery = $0 }
                    ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                    if !settings.history.isEmpty {
                        Button("Clear") {
                            SoundEffectManager.shared.play(.deleteOrClear)
                            settings.clearHistory()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                let filtered = settings.history.filter { item in
                    viewModel.searchQuery.isEmpty ||
                    item.finalText.localizedCaseInsensitiveContains(viewModel.searchQuery) ||
                    item.targetAppName.localizedCaseInsensitiveContains(viewModel.searchQuery)
                }

                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text(settings.history.isEmpty ? "No dictations yet — hold \(settings.hotkeyPreset.shortBadge) anywhere to try!" : "No matching transcripts")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            transcriptRow(item)
                        }
                    }
                }
            }
        }
    }

    private func statCard(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            Text(value)
                .font(.title2.bold())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private func transcriptRow(_ item: TranscriptRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.targetAppName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())

                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("• \(String(format: "%.1fs", item.durationSeconds)) • \(item.wordCount) words")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    SoundEffectManager.shared.play(.copyItem)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.finalText, forType: .string)
                    viewModel.copiedRecordID = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if viewModel.copiedRecordID == item.id { viewModel.copiedRecordID = nil }
                    }
                } label: {
                    Label(viewModel.copiedRecordID == item.id ? "Copied" : "Copy", systemImage: viewModel.copiedRecordID == item.id ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text(item.finalText)
                .font(.body)
                .textSelection(.enabled)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Engine & Models

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Speech-to-Text Engine")
                .font(.title2.bold())

            Picker("Backend", selection: Binding(
                get: { settings.backend },
                set: {
                    SoundEffectManager.shared.play(.optionPicked)
                    settings.backend = $0
                }
            )) {
                ForEach(TranscriptionBackend.allCases) { backend in
                    Text(backend.displayName).tag(backend)
                }
            }
            .pickerStyle(.segmented)

            Text(settings.backend.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if settings.backend == .whisperKit {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Local WhisperKit Models (CoreML)")
                        .font(.headline)

                    ForEach(WhisperModelVariant.allCases) { variant in
                        let isSelected = settings.whisperModel == variant
                        let isCached = coordinator.transcriptionService.isModelCachedLocally(
                            variant,
                            modelsDir: settings.modelsDirectoryURL
                        )
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .font(.system(size: 16))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(variant.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    if isCached {
                                        Text("Downloaded")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.green.opacity(0.16), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                    if coordinator.transcriptionService.loadedVariant == variant,
                                       case .ready = coordinator.transcriptionService.whisperStatus {
                                        Text("Active")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(variant.descriptionText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if isSelected, case .downloading(let progress) = coordinator.transcriptionService.whisperStatus {
                                ProgressView(value: progress)
                                    .frame(width: 90)
                            } else if isSelected, case .loading = coordinator.transcriptionService.whisperStatus {
                                ProgressView().controlSize(.small)
                            } else {
                                if isCached {
                                    Button("Load") {
                                        SoundEffectManager.shared.play(.addOrSuccess)
                                        settings.whisperModel = variant
                                        coordinator.transcriptionService.prepareWhisperModel(
                                            variant,
                                            modelsDir: settings.modelsDirectoryURL
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                    Button(role: .destructive) {
                                        SoundEffectManager.shared.play(.deleteOrClear)
                                        coordinator.transcriptionService.deleteCachedModel(
                                            variant,
                                            modelsDir: settings.modelsDirectoryURL
                                        )
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                } else {
                                    Button("Download") {
                                        SoundEffectManager.shared.play(.addOrSuccess)
                                        Analytics.capture("whisper_model_download_requested", properties: [
                                            "model": variant.rawValue
                                        ])
                                        settings.whisperModel = variant
                                        coordinator.transcriptionService.prepareWhisperModel(
                                            variant,
                                            modelsDir: settings.modelsDirectoryURL
                                        )
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.whisperModel = variant
                        }
                    }

                    if case .failed(let message) = coordinator.transcriptionService.whisperStatus {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer()
                            Button("Retry") {
                                SoundEffectManager.shared.play(.refreshAction)
                                coordinator.transcriptionService.deleteCachedModel(
                                    settings.whisperModel,
                                    modelsDir: settings.modelsDirectoryURL
                                )
                                coordinator.transcriptionService.prepareWhisperModel(
                                    settings.whisperModel,
                                    modelsDir: settings.modelsDirectoryURL
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            } else if settings.backend == .groq {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Groq API Key")
                        .font(.headline)
                    SecureField("gsk_...", text: Binding(
                        get: { settings.groqAPIKey },
                        set: { settings.groqAPIKey = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    Text("Uses whisper-large-v3-turbo over HTTPS (~200ms latency).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            } else if settings.backend == .openAI {
                VStack(alignment: .leading, spacing: 8) {
                    Text("OpenAI API Key")
                        .font(.headline)
                    SecureField("sk-...", text: Binding(
                        get: { settings.openAIAPIKey },
                        set: { settings.openAIAPIKey = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    Text("Uses gpt-4o-mini-transcribe over HTTPS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Spoken Language")
                        .font(.headline)
                    Spacer()
                    Picker("Language", selection: Binding(
                        get: { settings.languageCode },
                        set: {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.languageCode = $0
                        }
                    )) {
                        Text("English (en)").tag("en")
                        Text("Hinglish (English→EN, Hindi→Hinglish)").tag("hinglish")
                        Text("Auto-detect (multilingual)").tag("auto")
                        Text("Hindi (hi)").tag("hi")
                        Text("Spanish (es)").tag("es")
                        Text("French (fr)").tag("fr")
                        Text("German (de)").tag("de")
                    }
                    .frame(width: 260)
                }

                if settings.languageCode == "hinglish" && settings.backend == .whisperKit && !settings.whisperModel.isMultilingual {
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .foregroundStyle(.orange)
                        Text("You selected **Hinglish**, which needs a **Multilingual** model (current model is English-only).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Use Small Multilingual") {
                            SoundEffectManager.shared.play(.addOrSuccess)
                            settings.whisperModel = .smallMulti
                            coordinator.transcriptionService.prepareWhisperModel(
                                .smallMulti,
                                modelsDir: settings.modelsDirectoryURL
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Smart Formatting & Cleanup")
                    .font(.title3.bold())

                ForEach(CleanupMode.allCases) { mode in
                    let unavailableAppleAI = (mode == .appleIntelligence && !TextProcessor.isAppleIntelligenceAvailable)
                    HStack {
                        Image(systemName: settings.cleanupMode == mode ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(settings.cleanupMode == mode ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(mode.displayName)
                                    .font(.subheadline.weight(.semibold))
                                if unavailableAppleAI {
                                    Text("Unavailable on this Mac")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                }
                            }
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        SoundEffectManager.shared.play(.optionPicked)
                        settings.cleanupMode = mode
                    }
                }

                Toggle("Remove filler words (um, uh, erm)", isOn: Binding(
                    get: { settings.removeFillerWords },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        settings.removeFillerWords = $0
                    }
                ))
                .padding(.top, 4)

                if settings.cleanupMode == .cloudLLM {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Endpoint URL", text: Binding(
                            get: { settings.cloudLLMBaseURL },
                            set: { settings.cloudLLMBaseURL = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        TextField("Model ID", text: Binding(
                            get: { settings.cloudLLMModel },
                            set: { settings.cloudLLMModel = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        SecureField("LLM API Key", text: Binding(
                            get: { settings.cloudLLMAPIKey },
                            set: { settings.cloudLLMAPIKey = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                    .padding(12)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Dictionary & Snippets

    private var dictionarySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Personal Dictionary & Snippets")
                .font(.title2.bold())
            Text("Fix recurring spellings (e.g. \"voxly\" → \"Voxly\") or create voice snippets that expand a spoken phrase into full text.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                TextField("When I say…", text: Binding(
                    get: { viewModel.newSpoken },
                    set: { viewModel.newSpoken = $0 }
                ))
                .textFieldStyle(.roundedBorder)

                if viewModel.newIsSnippet {
                    TextEditor(text: Binding(
                        get: { viewModel.newReplacement },
                        set: { viewModel.newReplacement = $0 }
                    ))
                    .font(.body)
                    .frame(minHeight: 72, maxHeight: 110)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                } else {
                    TextField("Insert instead…", text: Binding(
                        get: { viewModel.newReplacement },
                        set: { viewModel.newReplacement = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

                HStack {
                    Toggle("Full phrase snippet (supports multi-line templates)", isOn: Binding(
                        get: { viewModel.newIsSnippet },
                        set: {
                            SoundEffectManager.shared.play(.toggleChanged)
                            viewModel.newIsSnippet = $0
                        }
                    ))
                    Spacer()
                    Button("Add Entry") {
                        let s = viewModel.newSpoken.trimmingCharacters(in: .whitespacesAndNewlines)
                        let r = viewModel.newReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !s.isEmpty, !r.isEmpty else {
                            SoundEffectManager.shared.play(.errorAlert)
                            return
                        }
                        SoundEffectManager.shared.play(.addOrSuccess)
                        Analytics.capture("dictionary_entry_added", properties: [
                            "is_snippet": viewModel.newIsSnippet
                        ])
                        settings.dictionaryEntries.insert(
                            DictionaryEntry(spoken: s, replacement: r, isSnippet: viewModel.newIsSnippet),
                            at: 0
                        )
                        viewModel.newSpoken = ""
                        viewModel.newReplacement = ""
                        viewModel.newIsSnippet = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

            LazyVStack(spacing: 8) {
                ForEach(settings.dictionaryEntries) { entry in
                    HStack {
                        Text(entry.isSnippet ? "SNIPPET" : "WORD")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background((entry.isSnippet ? Color.purple : Color.blue).opacity(0.16), in: Capsule())
                            .foregroundStyle(entry.isSnippet ? .purple : .blue)

                        Text(entry.spoken)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "arrow.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(entry.replacement)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer()

                        Button(role: .destructive) {
                            SoundEffectManager.shared.play(.deleteOrClear)
                            settings.dictionaryEntries.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(12)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Shortcuts & Audio

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Shortcuts & Audio")
                .font(.title2.bold())

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Global Hotkey")
                        .font(.headline)
                    Spacer()
                    Picker("Hotkey", selection: Binding(
                        get: { settings.hotkeyPreset },
                        set: {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.hotkeyPreset = $0
                            coordinator.restartHotkeyListener()
                        }
                    )) {
                        ForEach(HotkeyPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .frame(width: 240)
                }

                HStack {
                    Text("Trigger Behavior")
                        .font(.headline)
                    Spacer()
                    Picker("Trigger", selection: Binding(
                        get: { settings.triggerMode },
                        set: {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.triggerMode = $0
                            coordinator.configureHotkey()
                        }
                    )) {
                        ForEach(RecordingTriggerMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(width: 240)
                }

                Text("Tip: On macOS, if pressing Fn opens Emoji/Dictation, set System Settings → Keyboard → \"Press 🌐 key to\" → \"Do Nothing\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Microphone Input")
                        .font(.headline)
                    Spacer()
                    Picker("Microphone", selection: Binding(
                        get: { settings.selectedMicUID },
                        set: {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.selectedMicUID = $0
                            coordinator.audioRecorder.prewarm(deviceUID: $0)
                        }
                    )) {
                        ForEach(coordinator.availableMicrophones) { device in
                            Text(device.name).tag(device.id)
                        }
                    }
                    .frame(width: 240)

                    Button {
                        SoundEffectManager.shared.play(.refreshAction)
                        coordinator.refreshMicrophones()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Recording Sign")
                            .font(.headline)
                        Text(settings.recordingIndicatorStyle.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Recording Sign", selection: Binding(
                        get: { settings.recordingIndicatorStyle },
                        set: {
                            SoundEffectManager.shared.play(.optionPicked)
                            settings.recordingIndicatorStyle = $0
                        }
                    )) {
                        ForEach(RecordingIndicatorStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .frame(width: 240)
                }

                Toggle("Enable UI click sound effects", isOn: Binding(
                    get: { settings.uiSoundEffectsEnabled },
                    set: {
                        settings.uiSoundEffectsEnabled = $0
                        if $0 {
                            SoundEffectManager.shared.play(.toggleChanged)
                        }
                    }
                ))

                if settings.uiSoundEffectsEnabled {
                    DisclosureGroup(
                        "Customize Sound for Each UI Action",
                        isExpanded: Binding(
                            get: { viewModel.showCustomUISounds },
                            set: {
                                viewModel.showCustomUISounds = $0
                                SoundEffectManager.shared.play(.tabSwitch)
                            }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Choose any Kenney sound, macOS sound, None, or your own audio file.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Reset Defaults") {
                                    settings.resetUISoundChoices()
                                    SoundEffectManager.shared.play(.refreshAction)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            ForEach(AppUISoundEvent.allCases) { event in
                                let currentChoice = settings.soundChoice(for: event)
                                HStack(spacing: 8) {
                                    Text(event.displayName)
                                        .font(.caption)
                                        .frame(width: 145, alignment: .leading)
                                    Spacer()
                                    Picker(event.displayName, selection: Binding(
                                        get: { settings.soundChoice(for: event) },
                                        set: {
                                            settings.setSoundChoice($0, for: event)
                                            coordinator.previewSound(named: $0)
                                        }
                                    )) {
                                        ForEach(SoundChoice.choices(includingCustomValue: currentChoice)) { choice in
                                            Text(choice.displayName).tag(choice.name)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 175)

                                    Button {
                                        coordinator.previewSound(named: currentChoice)
                                    } label: {
                                        Image(systemName: "speaker.wave.2.fill")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Preview sound")

                                    Button {
                                        if let picked = pickCustomSoundFile() {
                                            settings.setSoundChoice(picked, for: event)
                                            coordinator.previewSound(named: picked)
                                        }
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Choose custom audio file (.wav, .mp3, .aiff, .m4a)")
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

                Toggle("Play press & release shortcut sound cues", isOn: Binding(
                    get: { settings.playSoundCues },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        settings.playSoundCues = $0
                    }
                ))

                if settings.playSoundCues {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Press / Start Sound")
                                .font(.subheadline)
                            Spacer()
                            Picker("Start Sound", selection: Binding(
                                get: { settings.startSoundName },
                                set: {
                                    settings.startSoundName = $0
                                    coordinator.previewSound(named: $0)
                                }
                            )) {
                                ForEach(SoundChoice.choices(includingCustomValue: settings.startSoundName)) { choice in
                                    Text(choice.displayName).tag(choice.name)
                                }
                            }
                            .frame(width: 175)

                            Button {
                                coordinator.previewSound(named: settings.startSoundName)
                            } label: {
                                Image(systemName: "speaker.wave.2.fill")
                            }
                            .buttonStyle(.bordered)
                            .help("Preview start sound")

                            Button {
                                if let picked = pickCustomSoundFile() {
                                    settings.startSoundName = picked
                                    coordinator.previewSound(named: picked)
                                }
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.bordered)
                            .help("Choose custom audio file")
                        }

                        HStack {
                            Text("Release / Stop Sound")
                                .font(.subheadline)
                            Spacer()
                            Picker("Release Sound", selection: Binding(
                                get: { settings.stopSoundName },
                                set: {
                                    settings.stopSoundName = $0
                                    coordinator.previewSound(named: $0)
                                }
                            )) {
                                ForEach(SoundChoice.choices(includingCustomValue: settings.stopSoundName)) { choice in
                                    Text(choice.displayName).tag(choice.name)
                                }
                            }
                            .frame(width: 175)

                            Button {
                                coordinator.previewSound(named: settings.stopSoundName)
                            } label: {
                                Image(systemName: "speaker.wave.2.fill")
                            }
                            .buttonStyle(.bordered)
                            .help("Preview release sound")

                            Button {
                                if let picked = pickCustomSoundFile() {
                                    settings.stopSoundName = picked
                                    coordinator.previewSound(named: picked)
                                }
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.bordered)
                            .help("Choose custom audio file")
                        }

                        HStack(spacing: 12) {
                            Text("Sound Volume")
                                .font(.subheadline)
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { settings.soundVolume },
                                    set: { settings.soundVolume = $0 }
                                ),
                                in: 0.15...1.0,
                                step: 0.05
                            )
                            .frame(width: 190)
                            Text("\(Int(settings.soundVolume * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 8) {
                    Image(systemName: "text.cursor")
                        .foregroundStyle(.secondary)
                    Text("Voxly records cleanly while you speak and pastes once you release the hotkey.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Restore previous clipboard after pasting", isOn: Binding(
                    get: { settings.restoreClipboard },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        settings.restoreClipboard = $0
                    }
                ))

                Toggle("Automatically press Return to send after pasting", isOn: Binding(
                    get: { settings.autoEnterAfterPaste },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        settings.autoEnterAfterPaste = $0
                    }
                ))

                Toggle("Launch Voxly automatically at Mac login", isOn: Binding(
                    get: { coordinator.launchAtLoginEnabled },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        coordinator.setLaunchAtLogin($0)
                    }
                ))

                Toggle("Share anonymous usage & crash stats (never audio or text)", isOn: Binding(
                    get: { settings.telemetryEnabled },
                    set: {
                        SoundEffectManager.shared.play(.toggleChanged)
                        settings.telemetryEnabled = $0
                    }
                ))

                HStack(spacing: 8) {
                    Circle()
                        .fill(coordinator.hotkeyManager.isTapActive ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(coordinator.hotkeyManager.isTapActive
                         ? "Global event tap active (works across OpenCode, Codex, ChatGPT, Claude, and all apps)"
                         : "Fallback listener active — grant Input Monitoring & Accessibility for best reliability")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Permissions

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("macOS Permissions")
                    .font(.title2.bold())
                Spacer()
                Button("Reveal in Finder") {
                    SoundEffectManager.shared.play(.buttonTap)
                    coordinator.permissions.revealAppInFinder()
                }
                .buttonStyle(.bordered)
                Button("Refresh") {
                    SoundEffectManager.shared.play(.refreshAction)
                    coordinator.permissions.refresh()
                    coordinator.restartHotkeyListener()
                }
                .buttonStyle(.bordered)
                Button("Quit & Reopen") {
                    SoundEffectManager.shared.play(.refreshAction)
                    coordinator.permissions.relaunchApp()
                }
                .buttonStyle(.borderedProminent)
            }

            Text("Running from: **\(coordinator.permissions.runningBundlePath)**. Global Hotkey Tap: **\(coordinator.hotkeyManager.isTapActive ? "Active" : "Waiting for Permission")**.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !coordinator.permissions.status.accessibility || !coordinator.permissions.status.inputMonitoring {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                        .padding(.top, 2)
                    Text("If **Voxly** is already toggled ON in System Settings, macOS may still hold an older build's signature. Click **−** to remove the old entry there, click **+** to add **\(coordinator.permissions.runningBundlePath)**, then click **Quit & Reopen** above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            permissionCard(
                title: "Microphone",
                detail: "Required to capture audio from your MacBook or headset mic.",
                granted: coordinator.permissions.status.microphone,
                onRequest: {
                    Task { _ = await coordinator.permissions.requestMicrophone() }
                },
                onOpenSettings: {
                    coordinator.permissions.openMicrophoneSettings()
                }
            )

            permissionCard(
                title: "Accessibility",
                detail: "Required to send ⌘V into whichever app you are currently typing in.",
                granted: coordinator.permissions.status.accessibility,
                onRequest: {
                    coordinator.permissions.requestAccessibilityPrompt()
                },
                onOpenSettings: {
                    coordinator.permissions.openAccessibilitySettings()
                }
            )

            permissionCard(
                title: "Input Monitoring",
                detail: "Required for reliable global Fn / Right Option key detection across apps.",
                granted: coordinator.permissions.status.inputMonitoring,
                onRequest: {
                    coordinator.permissions.requestInputMonitoring()
                    coordinator.restartHotkeyListener()
                },
                onOpenSettings: {
                    coordinator.permissions.openInputMonitoringSettings()
                }
            )

            permissionCard(
                title: "Speech Recognition (Optional)",
                detail: "Only needed if you choose Apple Speech as your transcription engine.",
                granted: coordinator.permissions.status.speechRecognition,
                onRequest: {
                    Task { _ = await coordinator.permissions.requestSpeechRecognition() }
                },
                onOpenSettings: {
                    coordinator.permissions.openSpeechRecognitionSettings()
                }
            )
        }
    }

    private func permissionCard(
        title: String,
        detail: String,
        granted: Bool,
        onRequest: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(granted ? .green : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if granted {
                Text("Granted")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.16), in: Capsule())
                    .foregroundStyle(.green)
            } else {
                Button("Grant") {
                    SoundEffectManager.shared.play(.addOrSuccess)
                    onRequest()
                }
                .buttonStyle(.borderedProminent)

                Button("System Settings") {
                    SoundEffectManager.shared.play(.buttonTap)
                    onOpenSettings()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private func pickCustomSoundFile() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Choose Sound"
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        return "file:\(url.path)"
    }
}
