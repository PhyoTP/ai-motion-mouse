import SwiftUI
import Foundation

struct ContentView: View {
    @State private var session = PointerSession()
    @AppStorage("receiverHost") private var host = ""
    @State private var pin = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Motion Mouse", systemImage: "cursorarrow.motionlines")
                .font(.largeTitle.bold())
            Label(session.status, systemImage: session.paired ? "link" : "antenna.radiowaves.left.and.right")
                .foregroundStyle(.secondary)
            Divider()
            #if os(macOS)
            Text("Mac receiver").font(.headline)
            if session.active {
                Text(ProcessInfo.processInfo.hostName).textSelection(.enabled)
                Text(session.code).font(.system(.largeTitle, design: .monospaced))
                Text("Enter this Mac’s hostname or Wi-Fi IP address and pairing code on your iPhone.")
            } else {
                Text("Connect both devices to the same Wi-Fi network, then start the receiver.")
            }
            Button(session.active ? "Stop receiver" : "Start receiver") {
                if session.active { session.stop() } else { session.listen() }
            }
            #else
            if session.paired {
                Text("Hold your iPhone in portrait. Turn left or right, or tip it up and down to move the pointer.")
                VStack {
                    Button("Left click") { session.click(right: false) }
                    Button("Right click") { session.click(right: true) }
                }
                Text("Sensitivity").font(.headline)
                Slider(value: $session.sensitivity, in: 200...1600)
                    .accessibilityLabel("Pointer sensitivity")
                .controlSize(.large)
            } else {
                Text("Start the receiver on your Mac, then enter its details here.")
                TextField("Mac hostname or IP address", text: $host)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Pairing code", text: $pin).keyboardType(.numberPad)
            }
            Button(session.active ? "Disconnect" : "Connect") {
                if session.active { session.stop() }
                else { session.connect(host: host.trimmingCharacters(in: .whitespacesAndNewlines), pin: pin) }
            }
            .disabled(!session.active && (host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pin.count != 8))
            #endif
        }
        .textFieldStyle(.roundedBorder)
        .buttonStyle(.borderedProminent)
        .padding(28)
        .frame(maxWidth: 500)
        .onDisappear { session.stop() }
        #if os(iOS)
        .onChange(of: phase) { _, next in
            if next == .background { session.stop() }
        }
        #endif
    }
}
#Preview{
    ContentView()
}
