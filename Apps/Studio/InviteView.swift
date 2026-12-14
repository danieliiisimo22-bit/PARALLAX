import Parallax
import SwiftUI

struct InviteView: View {
  @ObservedObject var d: Desk
  @State private var qr: CGImage?
  var invite: Invitation? { Invitation(host: d.ip, token: d.key) }
  var body: some View {
    VStack(spacing: 10) {
      if d.state == "Connected" {
        Label("Capture conectado", systemImage: "checkmark.circle.fill").foregroundStyle(.mint)
        Text("Pulsa Start capture en el iPhone.")
      } else if d.state == "Listening" {
        Text("Conecta tu iPhone").font(.title2.bold())
        if let qr {
          Image(decorative: qr, scale: 1).resizable().interpolation(.none).aspectRatio(
            contentMode: .fit
          )
          .frame(maxWidth: 300, maxHeight: 300)
          .accessibilityLabel("Código QR para conectar Capture")
          Text("Abre Capture y pulsa Escanear QR").font(.headline)
          Text(verbatim: d.ip).font(.body.monospaced()).textSelection(.enabled)
        } else {
          Text("Conecta el Mac a la red local o usa Bonjour.").foregroundStyle(.secondary)
        }
      } else {
        ProgressView().controlSize(.small)
        Text(d.state)
      }
    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
      .task(id: invite?.code) { qr = invite?.qr() }
  }
}
