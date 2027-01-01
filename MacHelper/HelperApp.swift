import SwiftUI
import CoreImage.CIFilterBuiltins
import ServiceManagement

@main
struct HelperApp: App {
    @StateObject private var host = Host()

    var body: some Scene {
        WindowGroup("DuoMac Helper") {
            HelperView(host: host).frame(minWidth: 760, minHeight: 720)
        }
    }
}

struct HelperView: View {
    @ObservedObject var host: Host
    @State private var copied = false
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(host.statusText)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(host.connected ? .green : .yellow)

                if !host.canCapture {
                    step("Allow the Mac's screen to be shown on your iPhone or iPad.", "Allow Screen Recording") {
                        host.askForCapture()
                    }
                }
                if !host.canControl {
                    step("Allow your iPhone or iPad to move the pointer and type. In Privacy & Security, open \(Host.controlPane), press + if you see it, and add DuoMac Helper.", "Open Privacy & Security") {
                        host.askForControl()
                    }
                }

                Text("Pair your iPhone or iPad").font(.system(size: 30, weight: .bold))
                HStack(alignment: .top, spacing: 28) {
                    if let qr = qrImage {
                        Image(nsImage: qr).interpolation(.none).resizable()
                            .frame(width: 300, height: 300)
                            .accessibilityLabel("Pairing code. Point your iPhone or iPad's Camera app at the screen.")
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Point your iPhone or iPad's Camera app here, or copy the code and paste it in DuoMac there.")
                        big(copied ? "Copied" : "Copy pairing code") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(host.pairing.link, forType: .string)
                            copied = true
                        }
                        Text("Treat this code like a password. Anyone with it can control this Mac.")
                            .foregroundStyle(.orange)
                    }
                }
                if !host.hasTailscale {
                    Text("Home Wi-Fi only for now. To connect from anywhere, install Tailscale on this Mac and your iPhone or iPad, then pair again.")
                }
                Toggle("Keep this Mac awake so it can always be reached", isOn: $host.keepAwake)
                Toggle("Open DuoMac Helper when I log in", isOn: $loginItem)
                    .onChange(of: loginItem) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        loginItem = SMAppService.mainApp.status == .enabled
                    }
                big("Unpair and make a new code") { confirmReset = true }
            }
            .font(.system(size: 22))
            .padding(36)
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .confirmationDialog("Unpair every device? Each one will need the new code to connect.", isPresented: $confirmReset) {
            Button("Unpair", role: .destructive) { host.resetPairing(); copied = false }
        }
    }

    private func step(_ text: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text)
            big(button, action)
            Text("If it still says this after you allow it, quit and reopen DuoMac Helper.")
                .font(.system(size: 18))
        }
    }

    private func big(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 24, weight: .bold)).padding(.horizontal, 18).padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
    }

    private var qrImage: NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(host.pairing.link.utf8)
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
