import Foundation

enum BroadcastDarwinNotification: String {
  case broadcastStarted = "iOS_BroadcastStarted"
  case broadcastStopped = "iOS_BroadcastStopped"
  case broadcastRequestStop = "iOS_BroadcastRequestStop"
}

/// Extension-local wrapper around `CFNotificationCenterGetDarwinNotifyCenter`
/// matching the notification names observed by `livekit_client`'s
/// `BroadcastManager` and posted by `MobileVoiceCallManager`.
final class BroadcastDarwinNotificationCenter {
  static let shared = BroadcastDarwinNotificationCenter()

  private let center = CFNotificationCenterGetDarwinNotifyCenter()
  private var handlers: [String: () -> Void] = [:]
  private let lock = NSLock()

  private init() {}

  func post(_ name: BroadcastDarwinNotification) {
    CFNotificationCenterPostNotification(
      center,
      CFNotificationName(name.rawValue as CFString),
      nil,
      nil,
      true
    )
  }

  func addObserver(
    _ observer: AnyObject,
    for name: BroadcastDarwinNotification,
    handler: @escaping () -> Void
  ) {
    lock.lock()
    handlers[name.rawValue] = handler
    lock.unlock()

    let observerPtr = Unmanaged.passUnretained(observer).toOpaque()
    CFNotificationCenterAddObserver(
      center,
      observerPtr,
      { _, _, cfName, _, _ in
        guard let rawName = cfName?.rawValue as String? else { return }
        BroadcastDarwinNotificationCenter.shared.invoke(rawName)
      },
      name.rawValue as CFString,
      nil,
      .deliverImmediately
    )
  }

  func removeObserver(_ observer: AnyObject, for name: BroadcastDarwinNotification) {
    lock.lock()
    handlers.removeValue(forKey: name.rawValue)
    lock.unlock()

    let observerPtr = Unmanaged.passUnretained(observer).toOpaque()
    CFNotificationCenterRemoveObserver(
      center,
      observerPtr,
      CFNotificationName(name.rawValue as CFString),
      nil
    )
  }

  private func invoke(_ rawName: String) {
    lock.lock()
    let callback = handlers[rawName]
    lock.unlock()
    DispatchQueue.main.async {
      callback?()
    }
  }
}
