import ApplicationServices
import Cocoa
import FlutterMacOS

/// System-wide voice hotkeys for macOS (Push-to-Talk, Mute, Deafen).
///
/// Uses a listen-only `CGEventTap` (falling back to `NSEvent` global/local
/// monitors if tap creation is refused) so hotkeys keep working while another
/// application has keyboard focus. Monitoring only runs between `start` and
/// `stop` (during an active voice call) and degrades cleanly when Input
/// Monitoring permission has not been granted.
final class GlobalHotkeys {
  private static let channelName = "com.daccord.app/global_hotkeys"
  private static let inputMonitoringSettingsURL =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"

  static let shared = GlobalHotkeys()

  private struct ChordBinding {
    let action: String
    let keyCode: Int
    let control: Bool
    let shift: Bool
    let alt: Bool
    let meta: Bool
  }

  private var channel: FlutterMethodChannel?
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var globalMonitor: Any?
  private var localMonitor: Any?

  private var pttKeyCode: Int?
  private var pttDown = false
  private var chords: [ChordBinding] = []
  private var heldChords = Set<String>()

  private init() {}

  static func register(with messenger: FlutterBinaryMessenger) {
    shared.attach(to: messenger)
  }

  static func stopMonitoring() {
    shared.stop()
  }

  private func attach(to messenger: FlutterBinaryMessenger) {
    let methodChannel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    channel = methodChannel
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "checkStatus":
      let granted = hasInputMonitoringPermission()
      result([
        "backend": "macos",
        "available": granted,
        "permissionGranted": granted,
        "detail": granted
          ? "Input Monitoring permission granted."
          : "Enable Input Monitoring for Daccord in System Settings → Privacy & Security → Input Monitoring.",
      ])

    case "requestPermission":
      result(requestInputMonitoringPermission())

    case "openPermissionSettings":
      result(openInputMonitoringSettings())

    case "start":
      let args = call.arguments as? [String: Any] ?? [:]
      result(start(arguments: args))

    case "stop":
      stop()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func hasInputMonitoringPermission() -> Bool {
    if #available(macOS 10.15, *) {
      return CGPreflightListenEventAccess() || AXIsProcessTrusted()
    }
    return AXIsProcessTrusted()
  }

  private func requestInputMonitoringPermission() -> Bool {
    if #available(macOS 10.15, *) {
      return CGRequestListenEventAccess()
    }
    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    let options = [promptKey: true] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
  }

  private func openInputMonitoringSettings() -> Bool {
    guard let url = URL(string: Self.inputMonitoringSettingsURL) else {
      return false
    }
    return NSWorkspace.shared.open(url)
  }

  private func start(arguments: [String: Any]) -> [String: Any] {
    stop()

    let granted = hasInputMonitoringPermission()
    guard granted else {
      return [
        "started": false,
        "permissionGranted": false,
        "watchesPushToTalk": false,
        "watchesVoiceChords": false,
        "detail":
          "Enable Input Monitoring for Daccord in System Settings → Privacy & Security → Input Monitoring.",
      ]
    }

    let requestedPtt = arguments["pushToTalkKeyCode"] as? Int
    var parsedChords: [ChordBinding] = []
    if let rawChords = arguments["chords"] as? [[String: Any]] {
      for entry in rawChords {
        guard
          let action = entry["action"] as? String,
          let keyCode = entry["keyCode"] as? Int
        else {
          continue
        }
        parsedChords.append(
          ChordBinding(
            action: action,
            keyCode: keyCode,
            control: entry["control"] as? Bool ?? false,
            shift: entry["shift"] as? Bool ?? false,
            alt: entry["alt"] as? Bool ?? false,
            meta: entry["meta"] as? Bool ?? false
          )
        )
      }
    }

    guard requestedPtt != nil || !parsedChords.isEmpty else {
      return [
        "started": false,
        "permissionGranted": true,
        "watchesPushToTalk": false,
        "watchesVoiceChords": false,
      ]
    }

    pttKeyCode = requestedPtt
    pttDown = false
    chords = parsedChords
    heldChords.removeAll()

    let installed = installEventTap() || installNSEventMonitors()
    if !installed {
      stop()
      return [
        "started": false,
        "permissionGranted": false,
        "watchesPushToTalk": false,
        "watchesVoiceChords": false,
        "detail": "macOS declined global keyboard monitoring.",
      ]
    }

    return [
      "started": true,
      "permissionGranted": true,
      "watchesPushToTalk": pttKeyCode != nil,
      "watchesVoiceChords": !chords.isEmpty,
    ]
  }

  private func stop() {
    if let source = runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
      runLoopSource = nil
    }
    if let tap = eventTap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
      eventTap = nil
    }
    if let monitor = globalMonitor {
      NSEvent.removeMonitor(monitor)
      globalMonitor = nil
    }
    if let monitor = localMonitor {
      NSEvent.removeMonitor(monitor)
      localMonitor = nil
    }
    pttKeyCode = nil
    pttDown = false
    chords.removeAll()
    heldChords.removeAll()
  }

  private func installEventTap() -> Bool {
    let eventMask: CGEventMask =
      (1 << CGEventType.keyDown.rawValue)
      | (1 << CGEventType.keyUp.rawValue)
      | (1 << CGEventType.flagsChanged.rawValue)

    let callback: CGEventTapCallBack = { _, type, event, userInfo in
      guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
      }
      let manager = Unmanaged<GlobalHotkeys>.fromOpaque(userInfo).takeUnretainedValue()
      manager.handleCGEvent(type: type, event: event)
      return Unmanaged.passUnretained(event)
    }

    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: eventMask,
        callback: callback,
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      )
    else {
      return false
    }

    guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
      CFMachPortInvalidate(tap)
      return false
    }

    eventTap = tap
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  private func installNSEventMonitors() -> Bool {
    let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      self?.handleNSEvent(event)
    }
    guard globalMonitor != nil else {
      return false
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      self?.handleNSEvent(event)
      return event
    }
    return true
  }

  private func handleCGEvent(type: CGEventType, event: CGEvent) {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap = eventTap {
        CGEvent.tapEnable(tap: tap, enable: true)
      }
      return
    }

    let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let flags = event.flags

    let control = flags.contains(.maskControl)
    let shift = flags.contains(.maskShift)
    let alt = flags.contains(.maskAlternate)
    let meta = flags.contains(.maskCommand)

    switch type {
    case .keyDown:
      handleKeyDown(
        keyCode: keyCode,
        isRepeat: isRepeat,
        control: control,
        shift: shift,
        alt: alt,
        meta: meta
      )
    case .keyUp:
      handleKeyUp(keyCode: keyCode)
    case .flagsChanged:
      handleFlagsChanged(
        keyCode: keyCode,
        control: control,
        shift: shift,
        alt: alt,
        meta: meta,
        capsLock: flags.contains(.maskAlphaShift)
      )
    default:
      break
    }
  }

  private func handleNSEvent(_ event: NSEvent) {
    let keyCode = Int(event.keyCode)
    let flags = event.modifierFlags
    let control = flags.contains(.control)
    let shift = flags.contains(.shift)
    let alt = flags.contains(.option)
    let meta = flags.contains(.command)

    switch event.type {
    case .keyDown:
      handleKeyDown(
        keyCode: keyCode,
        isRepeat: event.isARepeat,
        control: control,
        shift: shift,
        alt: alt,
        meta: meta
      )
    case .keyUp:
      handleKeyUp(keyCode: keyCode)
    case .flagsChanged:
      handleFlagsChanged(
        keyCode: keyCode,
        control: control,
        shift: shift,
        alt: alt,
        meta: meta,
        capsLock: flags.contains(.capsLock)
      )
    default:
      break
    }
  }

  private func handleKeyDown(
    keyCode: Int,
    isRepeat: Bool,
    control: Bool,
    shift: Bool,
    alt: Bool,
    meta: Bool
  ) {
    if isRepeat { return }

    if let ptt = pttKeyCode, ptt == keyCode, !pttDown {
      pttDown = true
      emit(action: "pushToTalk", pressed: true)
    }

    for chord in chords where chord.keyCode == keyCode {
      let matches =
        chord.control == control
        && chord.shift == shift
        && chord.alt == alt
        && chord.meta == meta
      if matches && !heldChords.contains(chord.action) {
        heldChords.insert(chord.action)
        emit(action: chord.action, pressed: true)
      }
    }
  }

  private func handleKeyUp(keyCode: Int) {
    if let ptt = pttKeyCode, ptt == keyCode, pttDown {
      pttDown = false
      emit(action: "pushToTalk", pressed: false)
    }

    for chord in chords where chord.keyCode == keyCode {
      heldChords.remove(chord.action)
    }
  }

  private func handleFlagsChanged(
    keyCode: Int,
    control: Bool,
    shift: Bool,
    alt: Bool,
    meta: Bool,
    capsLock: Bool
  ) {
    if let ptt = pttKeyCode, ptt == keyCode,
      let isDown = modifierKeyPressed(
        keyCode: keyCode,
        control: control,
        shift: shift,
        alt: alt,
        meta: meta,
        capsLock: capsLock
      )
    {
      if isDown != pttDown {
        pttDown = isDown
        emit(action: "pushToTalk", pressed: isDown)
      }
    }

    for chord in chords where heldChords.contains(chord.action) {
      let modifiersStillMatch =
        chord.control == control
        && chord.shift == shift
        && chord.alt == alt
        && chord.meta == meta
      if !modifiersStillMatch {
        heldChords.remove(chord.action)
      }
    }
  }

  private func modifierKeyPressed(
    keyCode: Int,
    control: Bool,
    shift: Bool,
    alt: Bool,
    meta: Bool,
    capsLock: Bool
  ) -> Bool? {
    switch keyCode {
    case 0x36, 0x37: return meta
    case 0x38, 0x3C: return shift
    case 0x3A, 0x3D: return alt
    case 0x3B, 0x3E: return control
    case 0x39: return capsLock
    default: return nil
    }
  }

  private func emit(action: String, pressed: Bool) {
    let payload: [String: Any] = [
      "action": action,
      "pressed": pressed,
    ]
    DispatchQueue.main.async { [weak self] in
      self?.channel?.invokeMethod("onHotkeyEvent", arguments: payload)
    }
  }
}
