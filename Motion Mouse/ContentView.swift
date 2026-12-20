import SwiftUI
import Foundation

struct ContentView: View {
    @State private var session = PointerSession()
    @AppStorage("receiverHost") private var host = ""
    @State private var pin = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader{geometry in
            VStack(spacing: 18) {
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
                if !session.paired {
                    Picker("Mode", selection: $session.mode) {
                        Text("Normal").tag(ControlMode.normal)
                        Text("Presenter").tag(ControlMode.presenter)
                    }
                    .pickerStyle(.segmented)
                    
                    if session.mode == .normal {
                        Text("Hold your iPhone in portrait. Turn left or right, or tip it up and down to move the pointer.")
                        HStack{
                            let size = geometry.size.width/2-28
                            VStack(alignment: .leading) {
                                Button("Left click") { session.click(right: false) }
                                    .bluesq(size: size)
                                Button("Right click") { session.click(right: true) }
                                    .bluesq(size: size)
                            }
                            .frame(height: size)
                            ScrollPad(size: size) { session.scroll(pixels: $0) }
                        }
                        .controlSize(.large)
                        Text("Sensitivity").font(.headline)
                        Slider(value: $session.sensitivity, in: 200...1600)
                            .accessibilityLabel("Pointer sensitivity")
                        
                    } else {
                        HStack {
                            Button { session.changeSlide(next: false) }label: {
                                Image(systemName: "arrow.left")
                                    .frame(width: 100, height: 100)
                            }
                            Button { session.changeSlide(next: true) }label: {
                                Image(systemName: "arrow.right")
                                    .frame(width: 100, height: 100)
                            }
                        }
                    }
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
}
#if os(iOS)
private struct ScrollPad: View {
    var size: CGFloat
    let scroll: (Int32) -> Void
    @State private var lastHeight: Int32 = 0
    @GestureState private var dragging = false

    var body: some View {
        Label("Scroll", systemImage: "arrow.up.and.down")
            .frame(width: size, height: size)
            .background(.tint.opacity(dragging ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { update(height: $0.translation.height) }
                    .onEnded {
                        update(height: $0.translation.height)
                        lastHeight = 0
                    }
            )
            .onChange(of: dragging) { _, active in
                if !active { lastHeight = 0 }
            }
            .accessibilityHint("Drag vertically to scroll on your Mac.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: scroll(40)
                case .decrement: scroll(-40)
                @unknown default: break
                }
            }
    }

    private func update(height: CGFloat) {
        let heightInPixels = Int32(height.rounded())
        let delta = heightInPixels - lastHeight
        lastHeight = heightInPixels
        if delta != 0 { scroll(-delta) }
    }
}
#endif

#Preview{
    ContentView()
}
extension Button{
    func bluesq(size: CGFloat) -> some View{
        self
            .frame(minWidth: size, maxHeight: .infinity)
            .background(Color.accentColor)
            .foregroundStyle(.primary)
            .mask(RoundedRectangle(cornerRadius: 16))
    }
}
