import Vision
import XCTest

@testable import Parallax

final class InvitationTests: XCTestCase {
  func testQR() throws {
    let value = try XCTUnwrap(Invitation(host: " 192,168,100,56 ", token: Link.key()))
    XCTAssertEqual(value.host, "192.168.100.56")
    let image = try XCTUnwrap(value.qr())
    let r = VNDetectBarcodesRequest()
    r.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([r])
    let payload = try XCTUnwrap(r.results?.first?.payloadStringValue)
    XCTAssertTrue(Invitation(code: payload) == value)
    for input in ["8.8.8.8", "127.0.0.1", "10.1", "192.168.0.999", "10.0.0.1:1234", "172.32.0.1"] {
      XCTAssertNil(Invitation.address(input))
    }
    XCTAssertNil(Invitation(code: "PLX1|192.168.0.1|bad"))
    XCTAssertNil(Invitation(code: "https://example.org"))
  }
}
