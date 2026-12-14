import CoreImage
import Darwin
import Foundation
import Network

public struct Invitation: Equatable {
  public let host: String
  public let token: String

  public static func normalize(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
  }
  public static func address(_ input: String) -> IPv4Address? {
    let text = normalize(input)
    guard let ip = IPv4Address(text), ip.debugDescription == text else { return nil }
    let a = Array(ip.rawValue)
    guard
      a[0] == 10 || (a[0] == 192 && a[1] == 168) || (a[0] == 172 && (16...31).contains(a[1]))
        || (a[0] == 169 && a[1] == 254)
    else { return nil }
    return ip
  }
  public init?(host: String, token: String) {
    guard Self.address(host) != nil, token.utf8.count == 24, Data(base64Encoded: token)?.count == 18
    else { return nil }
    self.host = Self.normalize(host)
    self.token = token
  }
  public init?(code: String) {
    let fields = code.trimmingCharacters(in: .whitespacesAndNewlines).split(
      separator: "|", omittingEmptySubsequences: false)
    guard fields.count == 3, fields[0] == "PLX1" else { return nil }
    self.init(host: String(fields[1]), token: String(fields[2]))
  }
  public var code: String { "PLX1|" + host + "|" + token }
  #if os(macOS)
    public func qr() -> CGImage? {
      guard
        let f = CIFilter(
          name: "CIQRCodeGenerator",
          parameters: ["inputMessage": Data(code.utf8), "inputCorrectionLevel": "M"]),
        let matrix = f.outputImage
      else { return nil }
      let image = matrix.composited(
        over: CIImage(color: .white).cropped(to: matrix.extent.insetBy(dx: -4, dy: -4))
      ).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
      return CIContext().createCGImage(image, from: image.extent)
    }
    public static var localAddresses: [String] {
      var first: UnsafeMutablePointer<ifaddrs>?
      guard getifaddrs(&first) == 0, let first else { return [] }
      defer { freeifaddrs(first) }
      var items = [(String, String)]()
      for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let row = ptr.pointee
        guard let addr = row.ifa_addr, addr.pointee.sa_family == AF_INET,
          row.ifa_flags & UInt32(IFF_UP) != 0
        else { continue }
        let name = String(cString: row.ifa_name)
        guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard
          getnameinfo(
            addr, socklen_t(addr.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST
          ) == 0
        else { continue }
        let host = String(cString: buf)
        if address(host) != nil { items.append((name, host)) }
      }
      return items.sorted {
        ($0.1.hasPrefix("169.254.") ? 1 : 0, $0.0) < ($1.1.hasPrefix("169.254.") ? 1 : 0, $1.0)
      }.map { $0.1 }
    }
  #endif
}
