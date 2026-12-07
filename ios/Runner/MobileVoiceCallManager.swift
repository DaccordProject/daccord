import AVFoundation
import CallKit
import Flutter
import Foundation
import MediaPlayer

/// Bridges Daccord's `com.daccord.app/mobile_call` MethodChannel on iOS.
///
/// * Keeps active voice calls alive in the background with `AVAudioSession`
///   (`.playAndRecord` / `.voiceChat` / Bluetooth HFP + A2DP).
/// * Exposes Lock Screen, Dynamic Island, and Bluetooth headset Mute and
///   Disconnect controls through CallKit (`CXProvider` + `CXCallController`),
///   with an `MPRemoteCommandCenter` fallback if CallKit rejects the request.
/// * Posts `iOS_BroadcastRequestStop` over Darwin notifications when the user
///   stops a ReplayKit screen share from inside Daccord.
final class MobileVoiceCallManager: NSObject, CXProviderDelegate {
  private static let channelName = "com.daccord.app/mobile_call"
  private static let broadcastRequestStopNotification = "iOS_BroadcastRequestStop"

  private let channel: FlutterMethodChannel
  private let callController = CXCallController()
  private lazy var provider: CXProvider = {
    let config = CXProviderConfiguration()
    config.supportsVideo = true
    config.maximumCallGroups = 1
    config.maximumCallsPerCallGroup = 1
    config.supportedHandleTypes = [.generic]
    config.includesCallsInRecents = false
    let instance = CXProvider(configuration: config)
    instance.setDelegate(self, queue: .main)
    return instance
  }()

  private var activeCallUUID: UUID?
  private var currentChannelName: String = "Voice call"
  private var currentMuted: Bool = false
  private var suppressMuteCallback: Bool = false
  private var suppressEndCallback: Bool = false
  private var usingRemoteCommandFallback: Bool = false
  private var togglePlayPauseTarget: Any?
  private var stopTarget: Any?

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    super.init()
    self.channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  deinit {
    teardownRemoteCommandFallback()
    provider.invalidate()
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "startCall":
      let name = (args?["channelName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let label = (name?.isEmpty == false) ? name! : "Voice call"
      let muted = args?["muted"] as? Bool ?? false
      startCall(channelName: label, muted: muted)
      result(nil)

    case "updateCall":
      let name = (args?["channelName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let muted = args?["muted"] as? Bool
      updateCall(channelName: name, muted: muted)
      result(nil)

    case "stopCall":
      stopCall()
      result(nil)

    case "startScreenCapture":
      // iOS screen capture is driven by livekit_client's BroadcastManager
      // (RPSystemBroadcastPickerView); nothing extra is needed before capture.
      result(true)

    case "stopScreenCapture":
      postDarwinNotification(Self.broadcastRequestStopNotification)
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Background Audio & Call Lifecycle

  private func configureAudioSessionForVoice() {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playAndRecord,
        mode: .voiceChat,
        options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
      )
      try session.setActive(true)
    } catch {
      // LiveKit / WebRTC's RTCAudioSession also manages AVAudioSession; keep
      // failures non-fatal so calls remain usable on simulator or restricted devices.
    }
  }

  private func startCall(channelName: String, muted: Bool) {
    currentChannelName = channelName
    currentMuted = muted
    configureAudioSessionForVoice()

    if let existingUUID = activeCallUUID {
      updateCall(channelName: channelName, muted: muted)
      _ = existingUUID
      return
    }

    let uuid = UUID()
    activeCallUUID = uuid

    let handle = CXHandle(type: .generic, value: channelName)
    let startAction = CXStartCallAction(call: uuid, handle: handle)
    startAction.isVideo = false
    startAction.contactIdentifier = channelName

    let transaction = CXTransaction(action: startAction)
    callController.request(transaction) { [weak self] error in
      DispatchQueue.main.async {
        guard let self else { return }
        if error != nil {
          // CallKit can be unavailable in restricted regions or test environments.
          // Fall back to Lock Screen / headset remote commands instead.
          self.activeCallUUID = nil
          self.activateRemoteCommandFallback()
          return
        }
        let update = CXCallUpdate()
        update.remoteHandle = handle
        update.localizedCallerName = channelName
        update.hasVideo = true
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        self.provider.reportCall(with: uuid, updated: update)

        if self.currentMuted {
          self.syncCallKitMute(uuid: uuid, muted: true)
        }
      }
    }
  }

  private func updateCall(channelName: String?, muted: Bool?) {
    if let name = channelName, !name.isEmpty {
      currentChannelName = name
      if let uuid = activeCallUUID {
        let update = CXCallUpdate()
        update.localizedCallerName = name
        provider.reportCall(with: uuid, updated: update)
      }
    }

    if let muted = muted, muted != currentMuted {
      currentMuted = muted
      if let uuid = activeCallUUID {
        syncCallKitMute(uuid: uuid, muted: muted)
      }
    }

    if usingRemoteCommandFallback {
      updateNowPlayingFallbackInfo()
    }
  }

  private func syncCallKitMute(uuid: UUID, muted: Bool) {
    suppressMuteCallback = true
    let muteAction = CXSetMutedCallAction(call: uuid, muted: muted)
    callController.request(CXTransaction(action: muteAction)) { [weak self] error in
      DispatchQueue.main.async {
        if error != nil {
          self?.suppressMuteCallback = false
        }
      }
    }
  }

  private func stopCall() {
    teardownRemoteCommandFallback()

    guard let uuid = activeCallUUID else { return }
    activeCallUUID = nil
    suppressEndCallback = true

    let endAction = CXEndCallAction(call: uuid)
    callController.request(CXTransaction(action: endAction)) { [weak self] error in
      DispatchQueue.main.async {
        if error != nil {
          self?.suppressEndCallback = false
          self?.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        }
      }
    }
  }

  // MARK: - MPRemoteCommandCenter Fallback

  private func activateRemoteCommandFallback() {
    guard !usingRemoteCommandFallback else {
      updateNowPlayingFallbackInfo()
      return
    }
    usingRemoteCommandFallback = true
    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.togglePlayPauseCommand.isEnabled = true
    togglePlayPauseTarget = commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.channel.invokeMethod("toggleMute", arguments: nil)
      return .success
    }
    commandCenter.stopCommand.isEnabled = true
    stopTarget = commandCenter.stopCommand.addTarget { [weak self] _ in
      self?.channel.invokeMethod("disconnect", arguments: nil)
      return .success
    }
    updateNowPlayingFallbackInfo()
  }

  private func updateNowPlayingFallbackInfo() {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: currentChannelName,
      MPMediaItemPropertyArtist: currentMuted ? "Daccord • Muted" : "Daccord • Voice connected",
      MPNowPlayingInfoPropertyIsLiveStream: true,
    ]
  }

  private func teardownRemoteCommandFallback() {
    guard usingRemoteCommandFallback else { return }
    usingRemoteCommandFallback = false
    let commandCenter = MPRemoteCommandCenter.shared()
    if let target = togglePlayPauseTarget {
      commandCenter.togglePlayPauseCommand.removeTarget(target)
      togglePlayPauseTarget = nil
    }
    if let target = stopTarget {
      commandCenter.stopCommand.removeTarget(target)
      stopTarget = nil
    }
    commandCenter.togglePlayPauseCommand.isEnabled = false
    commandCenter.stopCommand.isEnabled = false
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  // MARK: - CXProviderDelegate

  func providerDidReset(_ provider: CXProvider) {
    let hadCall = activeCallUUID != nil
    activeCallUUID = nil
    suppressMuteCallback = false
    suppressEndCallback = false
    teardownRemoteCommandFallback()
    if hadCall {
      channel.invokeMethod("disconnect", arguments: nil)
    }
  }

  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    configureAudioSessionForVoice()
    provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
    provider.reportOutgoingCall(with: action.callUUID, connectedAt: Date())
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    currentMuted = action.isMuted
    if suppressMuteCallback {
      suppressMuteCallback = false
    } else {
      channel.invokeMethod("setMute", arguments: ["muted": action.isMuted])
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    if activeCallUUID == action.callUUID {
      activeCallUUID = nil
    }
    if suppressEndCallback {
      suppressEndCallback = false
    } else {
      channel.invokeMethod("disconnect", arguments: nil)
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    // WebRTC's RTCAudioSession shares this audio session.
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    // WebRTC's RTCAudioSession cleans up when the call ends.
  }

  // MARK: - ReplayKit IPC

  private func postDarwinNotification(_ name: String) {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    CFNotificationCenterPostNotification(
      center,
      CFNotificationName(name as CFString),
      nil,
      nil,
      true
    )
  }
}
