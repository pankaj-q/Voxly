import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

@MainActor
final class HotkeyManager {
    enum Action {
        case startRecording(handsFree: Bool)
        case promoteToHandsFree
        case finishRecording
        case cancelRecording
    }

    var onAction: ((Action) -> Void)?
    private(set) var isTapActive = false

    private enum State {
        case idle
        case holding(startedAt: Date)
        case waitingForDoubleTap(releasedAt: Date, discardTask: Task<Void, Never>)
        case handsFreeLockingRelease
        case handsFreeActive
    }

    private var state: State = .idle
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isComboKeyDown = false

    private var preset: HotkeyPreset = .fnKey
    private var triggerMode: RecordingTriggerMode = .holdAndDoubleTap

    func configure(preset: HotkeyPreset, triggerMode: RecordingTriggerMode) {
        let presetChanged = self.preset != preset
        self.preset = preset
        self.triggerMode = triggerMode
        if presetChanged {
            resetState()
        }
    }

    func start() {
        stop()

        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)
        )

        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
            return manager.handleCGEvent(type: type, event: event)
        }

        var tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        )

        if tap == nil {
            tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: refcon
            )
        }

        if let tap {
            self.eventTap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            isTapActive = true
        } else {
            isTapActive = false
            installNSEventFallbacks()
        }
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        isTapActive = false
        resetState()
    }

    func forceResetToIdle() {
        resetState()
    }

    private func installNSEventFallbacks() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleNSEvent(event)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleNSEvent(event)
            }
            return event
        }
    }

    private func handleNSEvent(_ event: NSEvent) {
        let keyCode = Int64(event.keyCode)
        switch event.type {
        case .flagsChanged:
            let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            processModifierChange(keyCode: keyCode, flags: flags)
        case .keyDown:
            if keyCode == Int64(kVK_Escape) {
                _ = handleEscapeIfActive()
            } else if !event.isARepeat {
                let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                _ = processKeyDown(keyCode: keyCode, flags: flags)
            }
        case .keyUp:
            _ = processKeyUp(keyCode: keyCode)
        default:
            break
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Ignore synthetic key events posted by Voxly's own TextInserter
        if event.getIntegerValueField(.eventSourceUserData) == TextInserter.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        var shouldConsume = false

        switch type {
        case .flagsChanged:
            MainActor.assumeIsolated {
                processModifierChange(keyCode: keyCode, flags: flags)
            }
        case .keyDown:
            if keyCode == Int64(kVK_Escape) {
                shouldConsume = MainActor.assumeIsolated {
                    handleEscapeIfActive()
                }
            } else if !isRepeat {
                shouldConsume = MainActor.assumeIsolated {
                    processKeyDown(keyCode: keyCode, flags: flags)
                }
            } else if isComboKeyCode(keyCode) && isComboKeyDown {
                shouldConsume = true
            }
        case .keyUp:
            shouldConsume = MainActor.assumeIsolated {
                processKeyUp(keyCode: keyCode)
            }
        default:
            break
        }

        return shouldConsume ? nil : Unmanaged.passUnretained(event)
    }

    private func isComboKeyCode(_ keyCode: Int64) -> Bool {
        switch preset {
        case .optionSpace, .controlSpace:
            return keyCode == Int64(kVK_Space)
        default:
            return false
        }
    }

    private func processModifierChange(keyCode: Int64, flags: CGEventFlags) {
        switch preset {
        case .fnKey:
            let physicalFnDown = CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn)
            let isFnDown = flags.contains(.maskSecondaryFn) || physicalFnDown
            let otherMods: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
            if isFnDown && flags.intersection(otherMods).isEmpty {
                handleHotkeyPressed()
            } else if !isFnDown {
                handleHotkeyReleased()
            }

        case .rightOption:
            let physicalRightOptionDown = CGEventSource.keyState(.hidSystemState, key: 61)
            if keyCode == 61 {
                if flags.contains(.maskAlternate) || physicalRightOptionDown {
                    handleHotkeyPressed()
                } else {
                    handleHotkeyReleased()
                }
            } else if !flags.contains(.maskAlternate) && !physicalRightOptionDown {
                if case .holding = state { handleHotkeyReleased() }
                else if case .handsFreeLockingRelease = state { handleHotkeyReleased() }
            }

        case .rightCommand:
            let physicalRightCmdDown = CGEventSource.keyState(.hidSystemState, key: 54)
            if keyCode == 54 {
                if flags.contains(.maskCommand) || physicalRightCmdDown {
                    handleHotkeyPressed()
                } else {
                    handleHotkeyReleased()
                }
            } else if !flags.contains(.maskCommand) && !physicalRightCmdDown {
                if case .holding = state { handleHotkeyReleased() }
                else if case .handsFreeLockingRelease = state { handleHotkeyReleased() }
            }

        case .optionSpace:
            if isComboKeyDown && !flags.contains(.maskAlternate) {
                isComboKeyDown = false
                handleHotkeyReleased()
            }

        case .controlSpace:
            if isComboKeyDown && !flags.contains(.maskControl) {
                isComboKeyDown = false
                handleHotkeyReleased()
            }
        }
    }

    private func processKeyDown(keyCode: Int64, flags: CGEventFlags) -> Bool {
        switch preset {
        case .optionSpace:
            let hasOption = flags.contains(.maskAlternate)
            let disallowed = flags.intersection([.maskCommand, .maskControl, .maskShift])
            if keyCode == Int64(kVK_Space) && hasOption && disallowed.isEmpty {
                isComboKeyDown = true
                handleHotkeyPressed()
                return true
            }
        case .controlSpace:
            let hasControl = flags.contains(.maskControl)
            let disallowed = flags.intersection([.maskCommand, .maskAlternate, .maskShift])
            if keyCode == Int64(kVK_Space) && hasControl && disallowed.isEmpty {
                isComboKeyDown = true
                handleHotkeyPressed()
                return true
            }
        default:
            break
        }
        return false
    }

    private func processKeyUp(keyCode: Int64) -> Bool {
        switch preset {
        case .optionSpace, .controlSpace:
            if keyCode == Int64(kVK_Space) && isComboKeyDown {
                isComboKeyDown = false
                handleHotkeyReleased()
                return true
            }
        default:
            break
        }
        return false
    }

    private func handleEscapeIfActive() -> Bool {
        switch state {
        case .idle:
            return false
        case .waitingForDoubleTap(_, let discardTask):
            discardTask.cancel()
            state = .idle
            onAction?(.cancelRecording)
            return true
        case .holding, .handsFreeLockingRelease, .handsFreeActive:
            state = .idle
            onAction?(.cancelRecording)
            return true
        }
    }

    private func handleHotkeyPressed() {
        switch state {
        case .idle:
            switch triggerMode {
            case .toggleOnly:
                state = .handsFreeLockingRelease
                onAction?(.startRecording(handsFree: true))
            case .pushToTalkOnly, .holdAndDoubleTap:
                state = .holding(startedAt: Date())
                onAction?(.startRecording(handsFree: false))
            }

        case .waitingForDoubleTap(_, let discardTask):
            discardTask.cancel()
            state = .handsFreeLockingRelease
            onAction?(.promoteToHandsFree)

        case .handsFreeActive:
            state = .idle
            onAction?(.finishRecording)

        case .holding, .handsFreeLockingRelease:
            break
        }
    }

    private func handleHotkeyReleased() {
        switch state {
        case .idle:
            break

        case .holding(let startedAt):
            let heldDuration = Date().timeIntervalSince(startedAt)
            switch triggerMode {
            case .pushToTalkOnly:
                state = .idle
                if heldDuration < 0.16 {
                    onAction?(.cancelRecording)
                } else {
                    onAction?(.finishRecording)
                }

            case .holdAndDoubleTap:
                if heldDuration < 0.22 {
                    // Keep audio capture open briefly to see if this is a double-tap for hands-free mode
                    let discardTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(320))
                        guard !Task.isCancelled, let self else { return }
                        if case .waitingForDoubleTap = self.state {
                            self.state = .idle
                            self.onAction?(.cancelRecording)
                        }
                    }
                    state = .waitingForDoubleTap(releasedAt: Date(), discardTask: discardTask)
                } else {
                    state = .idle
                    onAction?(.finishRecording)
                }

            case .toggleOnly:
                break
            }

        case .handsFreeLockingRelease:
            state = .handsFreeActive

        case .waitingForDoubleTap, .handsFreeActive:
            break
        }
    }

    private func resetState() {
        if case .waitingForDoubleTap(_, let discardTask) = state {
            discardTask.cancel()
        }
        state = .idle
        isComboKeyDown = false
    }
}
