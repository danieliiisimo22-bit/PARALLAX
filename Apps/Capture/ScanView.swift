import Parallax
import SwiftUI
import VisionKit

struct ScanView: UIViewControllerRepresentable {
  let complete: (Invitation?) -> Void
  final class Delegate: NSObject, DataScannerViewControllerDelegate {
    let complete: (Invitation?) -> Void
    var finished = false
    init(_ callback: @escaping (Invitation?) -> Void) { complete = callback }
    func dataScanner(
      _ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      guard !finished else { return }
      for item in addedItems {
        guard case .barcode(let code) = item, let text = code.payloadStringValue,
          let invite = Invitation(code: text)
        else { continue }
        finished = true
        scanner.stopScanning()
        complete(invite)
        return
      }
    }
    func dataScanner(
      _ scanner: DataScannerViewController,
      becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
    ) {
      if !finished {
        finished = true
        complete(nil)
      }
    }
  }
  func makeCoordinator() -> Delegate { Delegate(complete) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
      recognizesMultipleItems: false, isGuidanceEnabled: false, isHighlightingEnabled: true)
    scanner.delegate = context.coordinator
    DispatchQueue.main.async {
      do { try scanner.startScanning() } catch { complete(nil) }
    }
    return scanner
  }
  func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
  static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Delegate)
  {
    coordinator.finished = true
    scanner.stopScanning()
  }
}
