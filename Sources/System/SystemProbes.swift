import AppKit
import CoreAudio
import CoreGraphics
import CoreMediaIO
import IOKit.pwr_mgt

/// What the rest of the Mac is doing right now. Cheap to read; the app samples it every few seconds.
struct SystemSnapshot: Equatable {
    /// The app in front, if any.
    var frontmost: FrontApp?
    /// The frontmost app is the one keeping the display awake and has a window covering a whole display: a
    /// fullscreen video.
    var frontmostIsFullscreen = false
    /// A regular app is keeping the display awake, which players and browsers do while video plays.
    var videoAppName: String?
    /// The camera or a microphone is in use (a call or a meeting).
    var inCall = false

    struct FrontApp: Equatable {
        var bundleID: String
        var name: String
        var isGame: Bool
    }
}

/// Reads `SystemSnapshot` from public APIs that need no permission prompt.
enum SystemProbes {
    /// Seconds since the last keyboard, mouse or trackpad event, from the window server. Needs no permission.
    static func idleSeconds() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static func snapshot(ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> SystemSnapshot {
        let front = NSWorkspace.shared.frontmostApplication
        var snapshot = SystemSnapshot()
        let players = displayAwakeApps(ownPID: ownPID)
        let frontPlayer = players.first { $0.processIdentifier == front?.processIdentifier }
        if let player = frontPlayer ?? players.first {
            snapshot.videoAppName = player.localizedName ?? player.bundleIdentifier ?? "Video"
        }
        if let front, front.processIdentifier != ownPID {
            snapshot.frontmost = .init(
                bundleID: front.bundleIdentifier ?? "",
                name: front.localizedName ?? "",
                isGame: isGame(front)
            )
            // Fullscreen counts only for the app playing the video (fullscreen Xcode beside a video on another
            // display is work), and the window list is the costliest read.
            if frontPlayer != nil {
                snapshot.frontmostIsFullscreen = hasFullscreenWindow(pid: front.processIdentifier)
            }
        }
        snapshot.inCall = callInProgress()
        return snapshot
    }

    /// The camera or a microphone is in use by an app.
    private static func callInProgress() -> Bool { cameraInUse() || microphoneInUse() }

    /// Loads the CoreAudio and CoreMediaIO plug-ins (~0.4 s the first time), so the first probe on the main thread
    /// doesn't pay for it. Safe off the main thread: it touches no AppKit.
    nonisolated static func warmUp() {
        _ = cameraInUse()
        _ = recordingAudioProcesses()
    }

    // MARK: - Games

    private static var gameCache: [String: Bool] = [:]

    /// The app says it's a game: a games category (`public.app-category.games`, `.action-games`, …) or Game Mode
    /// support in its Info.plist, or it lives in a Steam library.
    /// ponytail: Info.plist heuristics; games that declare none of these need the paused-apps list.
    private static func isGame(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL else { return false }
        let key = url.path
        if let cached = gameCache[key] { return cached }
        let info = Bundle(url: url)?.infoDictionary ?? [:]
        let category = info["LSApplicationCategoryType"] as? String ?? ""
        let result = category.contains("games")
            || info["LSSupportsGameMode"] as? Bool == true
            || info["GCSupportsGameMode"] as? Bool == true
            || key.contains("/steamapps/")
        gameCache[key] = result
        return result
    }

    // MARK: - Fullscreen

    /// A normal-layer window of `pid` covers a whole display: full width, and full height or all of it below the
    /// notch. Window bounds need no Screen Recording permission (only titles do).
    private static func hasFullscreenWindow(pid: pid_t) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return false }
        // CGDisplayBounds and window bounds share the same top-left global coordinates.
        let displays = NSScreen.screens.compactMap { screen -> (bounds: CGRect, notch: CGFloat)? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            return (CGDisplayBounds(id), screen.safeAreaInsets.top)
        }
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return false }
            return displays.contains { display in
                abs(bounds.width - display.bounds.width) < 1
                    && abs(bounds.minX - display.bounds.minX) < 1
                    && bounds.height >= display.bounds.height - display.notch - 1
                    && bounds.maxY >= display.bounds.maxY - 1
            }
        }
    }

    // MARK: - Video

    /// Keep-awake utilities that hold display assertions all day. Most are menu bar apps and are skipped anyway by
    /// the regular-app check below; this catches the ones with a Dock icon.
    private static let keepAwakeApps: Set<String> = [
        "com.if.Amphetamine", "info.marcel-dierkes.KeepingYouAwake", "com.lightheadsw.caffeine",
        "com.sindresorhus.Lungo", "sh.gyorgy.keepresso", "com.apphousekitchen.aldente-pro",
    ]

    /// Regular (Dock) apps holding a "prevent display sleep" power assertion. Browsers and players take one while
    /// video plays and release it on pause. Daemons, helpers and menu bar keep-awake tools are ignored.
    /// ponytail: owner-pid only; a player whose assertion sits in an XPC helper is missed. Upgrade path: map the
    /// helper to its responsible app.
    private static func displayAwakeApps(ownPID: pid_t) -> [NSRunningApplication] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return byProcess.compactMap { pidNumber, assertions in
            let pid = pidNumber.int32Value
            guard pid != ownPID,
                  assertions.contains(where: {
                      let type = $0[kIOPMAssertionTypeKey] as? String
                      return type == kIOPMAssertionTypePreventUserIdleDisplaySleep || type == "NoDisplaySleepAssertion"
                  }),
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular,
                  !keepAwakeApps.contains(app.bundleIdentifier ?? "") else { return nil }
            return app
        }
    }

    // MARK: - Calls

    nonisolated private static func cameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == 0,
              size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &size,
                                        &devices) == 0 else { return false }
        return devices.contains { device in
            var running = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var value: UInt32 = 0
            var valueSize = UInt32(MemoryLayout<UInt32>.size)
            return CMIOObjectGetPropertyData(device, &running, 0, nil, valueSize, &valueSize, &value) == 0 && value != 0
        }
    }

    /// A regular (Dock) app, or one of its helper processes, is recording audio. Asks each audio client
    /// (`kAudioProcessPropertyIsRunningInput`) rather than each device, since a headset's device also runs whenever it
    /// plays sound. Menu bar tools that keep the mic open all day (notch visualizers, dictation hotkeys) don't count.
    private static func microphoneInUse() -> Bool {
        let recording = recordingAudioProcesses()
        guard !recording.isEmpty else { return false }
        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let regularPIDs = Set(regularApps.map(\.processIdentifier))
        let regularBundleIDs = regularApps.compactMap(\.bundleIdentifier)
        return recording.contains { process in
            if regularPIDs.contains(pid_t(bitPattern: audioProperty(kAudioProcessPropertyPID, of: process))) {
                return true
            }
            // Helpers record for web calls: com.google.Chrome.helper belongs to com.google.Chrome (IDs differ in
            // case for some browsers). Safari and other WebKit apps record in WebKit's GPU process, FaceTime in
            // avconferenced.
            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var bundleID: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &bundleAddress, 0, nil, &bundleSize, &bundleID) == 0,
                  let helper = bundleID?.takeRetainedValue() as String? else { return false }
            let id = helper.lowercased()
            return callServices.contains { id.hasPrefix($0) }
                || regularBundleIDs.contains { id.hasPrefix($0.lowercased() + ".") }
        }
    }

    /// System services that record only for a call: WebKit's GPU process (Safari, web views) and FaceTime's.
    private static let callServices = ["com.apple.webkit.gpu", "com.apple.avconferenced"]

    /// CoreAudio process objects that are recording right now.
    nonisolated private static func recordingAudioProcesses() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == 0
        else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size,
                                         &processes) == 0 else { return [] }
        return processes.filter { audioProperty(kAudioProcessPropertyIsRunningInput, of: $0) != 0 }
    }

    nonisolated private static func audioProperty(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var valueSize = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &valueSize, &value) == 0 ? value : 0
    }
}
