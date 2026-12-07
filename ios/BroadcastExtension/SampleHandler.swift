import CoreImage
import Foundation
import ImageIO
import ReplayKit

/// ReplayKit Broadcast Upload Extension handler that streams iOS screen frames
/// to Daccord's main app over the App Group Unix domain socket (`rtc_SSFD`) in
/// the exact `CFHTTPMessage` framing `flutter_webrtc`'s
/// `FlutterSocketConnectionFrameReader` expects.
final class SampleHandler: RPBroadcastSampleHandler {
  private static let defaultAppGroupIdentifier = "group.com.cattrall.daccord"
  private static let socketFileName = "rtc_SSFD"
  private static let maxLongSide: CGFloat = 1280.0
  private static let jpegQuality: CGFloat = 0.5
  private static let minFrameIntervalNs: UInt64 = 33_000_000 // ~30 fps cap to stay within 50 MB RAM

  private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
  private let colorSpace = CGColorSpaceCreateDeviceRGB()
  private let uploadQueue = DispatchQueue(label: "com.cattrall.daccord.broadcast.upload", qos: .userInteractive)

  private var clientConnection: SocketConnection?
  private var isUploading = false
  private var lastFrameTimeNs: UInt64 = 0
  private var observingStopNotification = false

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    observeStopRequests()
    BroadcastDarwinNotificationCenter.shared.post(.broadcastStarted)

    guard let socketPath = socketFilePath() else {
      finishWithError(code: -1, message: "Missing App Group container for screen sharing.")
      return
    }
    openSocketWithRetry(path: socketPath, attempt: 0)
  }

  override func broadcastPaused() {
    // Frame delivery pauses automatically; keep the socket open so resume is instant.
  }

  override func broadcastResumed() {
    // Frame delivery resumes automatically.
  }

  override func broadcastFinished() {
    removeStopObserver()
    clientConnection?.close()
    clientConnection = nil
    BroadcastDarwinNotificationCenter.shared.post(.broadcastStopped)
  }

  override func processSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    with sampleBufferType: RPSampleBufferType
  ) {
    guard sampleBufferType == .video else { return }
    guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else {
      return
    }
    guard let connection = clientConnection, connection.isOpen else { return }

    let nowNs = DispatchTime.now().uptimeNanoseconds
    if nowNs &- lastFrameTimeNs < Self.minFrameIntervalNs {
      return
    }

    uploadQueue.async { [weak self] in
      guard let self, !self.isUploading else { return }
      self.isUploading = true
      defer { self.isUploading = false }

      self.lastFrameTimeNs = DispatchTime.now().uptimeNanoseconds
      autoreleasepool {
        guard let payload = self.serializeFrame(sampleBuffer) else { return }
        connection.write(payload)
      }
    }
  }

  // MARK: - Frame Serialization (FlutterSocketConnectionFrameReader wire format)

  private func serializeFrame(_ sampleBuffer: CMSampleBuffer) -> Data? {
    guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }

    var ciImage = CIImage(cvPixelBuffer: imageBuffer)
    let extent = ciImage.extent
    let longSide = max(extent.width, extent.height)
    if longSide > Self.maxLongSide, longSide > 0 {
      let scale = Self.maxLongSide / longSide
      ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    let scaledExtent = ciImage.extent
    let width = max(1, Int(scaledExtent.width.rounded()))
    let height = max(1, Int(scaledExtent.height.rounded()))

    let orientation = orientationFrom(sampleBuffer)
    let options: [CIImageRepresentationOption: Any] = [
      kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: Self.jpegQuality
    ]
    guard let jpegData = ciContext.jpegRepresentation(
      of: ciImage,
      colorSpace: colorSpace,
      options: options
    ) else {
      return nil
    }

    let message = CFHTTPMessageCreateResponse(
      kCFAllocatorDefault,
      200,
      nil,
      kCFHTTPVersion1_1
    ).takeRetainedValue()
    CFHTTPMessageSetHeaderFieldValue(message, "Content-Length" as CFString, "\(jpegData.count)" as CFString)
    CFHTTPMessageSetHeaderFieldValue(message, "Buffer-Width" as CFString, "\(width)" as CFString)
    CFHTTPMessageSetHeaderFieldValue(message, "Buffer-Height" as CFString, "\(height)" as CFString)
    CFHTTPMessageSetHeaderFieldValue(
      message,
      "Buffer-Orientation" as CFString,
      "\(orientation.rawValue)" as CFString
    )
    CFHTTPMessageSetBody(message, jpegData as CFData)

    guard let serialized = CFHTTPMessageCopySerializedMessage(message)?.takeRetainedValue() else {
      return nil
    }
    return serialized as Data
  }

  private func orientationFrom(_ sampleBuffer: CMSampleBuffer) -> CGImagePropertyOrientation {
    guard let rawAttachment = CMGetAttachment(
      sampleBuffer,
      key: RPVideoSampleOrientationKey as CFString,
      attachmentModeOut: nil
    ) as? NSNumber else {
      return .up
    }
    return CGImagePropertyOrientation(rawValue: rawAttachment.uint32Value) ?? .up
  }

  // MARK: - Socket & IPC Lifecycle

  private func socketFilePath() -> String? {
    let groupId = (Bundle.main.object(forInfoDictionaryKey: "RTCAppGroupIdentifier") as? String)
      ?? Self.defaultAppGroupIdentifier
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: groupId
    ) else {
      return nil
    }
    return container.appendingPathComponent(Self.socketFileName).path
  }

  private func openSocketWithRetry(path: String, attempt: Int) {
    let connection = SocketConnection(filePath: path)
    connection.didClose = { [weak self] error in
      guard let self else { return }
      if error != nil {
        self.finishWithError(code: -2, message: "Screen sharing ended.")
      }
    }
    if connection.open() {
      clientConnection = connection
      return
    }
    // Main app starts FlutterBroadcastScreenCapturer asynchronously after
    // receiving iOS_BroadcastStarted; retry briefly until the socket binds.
    if attempt >= 20 {
      finishWithError(code: -3, message: "Could not connect to Daccord.")
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
      self?.openSocketWithRetry(path: path, attempt: attempt + 1)
    }
  }

  private func observeStopRequests() {
    guard !observingStopNotification else { return }
    observingStopNotification = true
    BroadcastDarwinNotificationCenter.shared.addObserver(self, for: .broadcastRequestStop) { [weak self] in
      self?.finishWithError(code: 0, message: "Screen sharing stopped.")
    }
  }

  private func removeStopObserver() {
    guard observingStopNotification else { return }
    observingStopNotification = false
    BroadcastDarwinNotificationCenter.shared.removeObserver(self, for: .broadcastRequestStop)
  }

  private func finishWithError(code: Int, message: String) {
    removeStopObserver()
    clientConnection?.close()
    clientConnection = nil
    BroadcastDarwinNotificationCenter.shared.post(.broadcastStopped)
    let error = NSError(
      domain: "com.cattrall.daccord.BroadcastExtension",
      code: code,
      userInfo: [NSLocalizedDescriptionKey: message]
    )
    finishBroadcastWithError(error)
  }
}
