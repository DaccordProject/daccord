import Foundation

/// Minimal POSIX `AF_UNIX` stream client used by the ReplayKit Broadcast Upload
/// Extension to send framed screen buffers to `flutter_webrtc`'s
/// `FlutterSocketConnection` server in the main app.
final class SocketConnection: NSObject {
  private let filePath: String
  private var fileDescriptor: Int32 = -1
  private let lock = NSLock()

  var didClose: ((Error?) -> Void)?

  var isOpen: Bool {
    lock.lock()
    defer { lock.unlock() }
    return fileDescriptor >= 0
  }

  init(filePath: String) {
    self.filePath = filePath
    super.init()
  }

  deinit {
    close()
  }

  func open() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard fileDescriptor < 0 else { return true }

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }

    var noSigPipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard filePath.utf8.count < maxPathLen else {
      Darwin.close(fd)
      return false
    }
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      filePath.withCString { cstr in
        strncpy(UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self), cstr, maxPathLen - 1)
      }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let result = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        Darwin.connect(fd, sockPtr, addrLen)
      }
    }
    if result != 0 {
      Darwin.close(fd)
      return false
    }

    fileDescriptor = fd
    return true
  }

  func write(_ data: Data) {
    lock.lock()
    let fd = fileDescriptor
    lock.unlock()
    guard fd >= 0 else { return }

    data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var bytesWritten = 0
      while bytesWritten < data.count {
        let written = Darwin.write(fd, base.advanced(by: bytesWritten), data.count - bytesWritten)
        if written <= 0 {
          let err = NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: nil)
          close()
          didClose?(err)
          return
        }
        bytesWritten += written
      }
    }
  }

  func close() {
    lock.lock()
    let fd = fileDescriptor
    fileDescriptor = -1
    lock.unlock()
    if fd >= 0 {
      Darwin.close(fd)
    }
  }
}
