import Foundation
import Network
import Observation
#if os(macOS)
import ApplicationServices
#else
import CoreMotion
#endif

enum ControlMode: Hashable {
    case normal, presenter
}

@MainActor @Observable
final class PointerSession {
    var status = "Offline"
    var active = false
    var paired = false
    var sensitivity = 650.0
    var code = ""
    private var connection: NWConnection?
    private var buffer = Data()
    private var timeout: Task<Void, Never>?
    private let port: NWEndpoint.Port = 49483
    #if os(macOS)
    private var listener: NWListener?
    #else
    var mode: ControlMode = .normal {
        didSet {
            guard paired, mode != oldValue else { return }
            if mode == .normal { startMotion() } else { motion.stopDeviceMotionUpdates() }
        }
    }

    func scroll(pixels: Int32) {
        if paired && mode == .normal { send("scroll \(pixels)") }
    }

    func changeSlide(next: Bool) {
        if paired && mode == .presenter { send(next ? "next" : "previous") }
    }

    private let motion = CMMotionManager()
    #endif

    private var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
    }

    func stop(_ message: String = "Offline") {
        #if os(macOS)
        listener?.cancel()
        listener = nil
        #else
        motion.stopDeviceMotionUpdates()
        #endif
        timeout?.cancel()
        connection?.cancel()
        connection = nil
        buffer.removeAll()
        active = false
        paired = false
        status = message
    }

    #if os(macOS)
    func listen() {
        stop()
        guard CGPreflightPostEventAccess() || CGRequestPostEventAccess() else {
            status = "Allow Accessibility access in System Settings, then start again."
            return
        }
        do {
            let server = try NWListener(using: parameters, on: port)
            listener = server
            code = String(Int.random(in: 10000000...99999999))
            active = true
            status = "Starting receiver…"
            server.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self, self.listener === server else { return }
                    if case .ready = state { self.status = "Waiting for iPhone" }
                    if case .failed(let error) = state { self.stop(error.localizedDescription) }
                }
            }
            server.newConnectionHandler = { [weak self] peer in
                MainActor.assumeIsolated {
                    guard let self, self.listener === server, self.connection == nil else {
                        peer.cancel()
                        return
                    }
                    self.attach(peer)
                }
            }
            server.start(queue: .main)
        } catch { stop(error.localizedDescription) }
    }
    #else
    func connect(host: String, pin: String) {
        stop()
        guard motion.isDeviceMotionAvailable else {
            status = "Device motion requires a physical iPhone."
            return
        }
        code = pin
        active = true
        status = "Connecting…"
        attach(NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters))
    }

    private func startMotion() {
        motion.deviceMotionUpdateInterval = 1 / 60
        var previous: TimeInterval?
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, error in
            MainActor.assumeIsolated {
                guard let self, self.paired, self.mode == .normal else { return }
                if let error { self.stop(error.localizedDescription); return }
                guard let sample else { return }
                defer { previous = sample.timestamp }
                guard let previous else { return }
                let dt = min(max(sample.timestamp - previous, 0), 0.05)
                let rate = sample.rotationRate
                let gravity = sample.gravity
                let yaw = rate.x * gravity.x + rate.y * gravity.y + rate.z * gravity.z
                let scale = self.sensitivity * dt
                func delta(_ rate: Double) -> Double {
                    let magnitude = max(0, abs(rate) - 0.025)
                    return (rate < 0 ? -magnitude : magnitude) * scale
                }
                let x = delta(yaw)
                let y = delta(-rate.x)
                if x != 0 || y != 0 { self.send("move \(x) \(y)") }
            }
        }
    }

    func click(right: Bool) {
        if paired { send(right ? "right" : "left") }
    }
    #endif

    private func attach(_ peer: NWConnection) {
        connection = peer
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, self.connection === peer, !self.paired else { return }
            self.endPeer("Pairing timed out")
        }
        peer.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.connection === peer else { return }
                switch state {
                case .ready:
                    #if !os(macOS)
                    self.send("pair " + self.code)
                    #endif
                    self.read(peer)
                case .failed(let error): self.endPeer(error.localizedDescription)
                default: break
                }
            }
        }
        peer.start(queue: .main)
    }

    private func endPeer(_ reason: String) {
        #if os(macOS)
        connection?.cancel()
        connection = nil
        buffer.removeAll()
        timeout?.cancel()
        paired = false
        status = "Waiting for iPhone"
        #else
        stop(reason)
        #endif
    }

    private func send(_ line: String) {
        connection?.send(content: Data((line + "\n").utf8), completion: .idempotent)
    }

    private func read(_ peer: NWConnection) {
        peer.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === peer else { return }
                if let data { self.buffer.append(data) }
                while let newline = self.buffer.firstIndex(of: 10) {
                    let line = String(decoding: self.buffer[..<newline], as: UTF8.self)
                    self.buffer.removeSubrange(...newline)
                    self.handle(line)
                    guard self.connection === peer else { return }
                }
                if done || error != nil || self.buffer.count > 256 {
                    self.endPeer("Connection closed. Check the address and pairing code.")
                } else { self.read(peer) }
            }
        }
    }

    private func handle(_ line: String) {
        #if os(macOS)
        if !paired {
            guard line == "pair " + code else { endPeer("Incorrect code"); return }
            paired = true
            status = "iPhone connected"
            send("ready")
            return
        }
        if line.hasPrefix("scroll "), let pixels = Int32(line.dropFirst(7)), pixels != 0 {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: pixels, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            return
        }
        switch line {
        case "scrollUp", "scrollDown":
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                    wheel1: line == "scrollUp" ? 1 : -1, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            return
        case "next", "previous":
            // macOS virtual key codes for the right and left arrows.
            let key: CGKeyCode = line == "next" ? 124 : 123
            for down in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)?.post(tap: .cghidEventTap)
            }
            return
        default:
            break
        }
        guard let point = CGEvent(source: nil)?.location else { return }
        if line == "left" || line == "right" {
            let right = line == "right"
            for type: CGEventType in [right ? .rightMouseDown : .leftMouseDown, right ? .rightMouseUp : .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                        mouseButton: right ? .right : .left)?.post(tap: .cghidEventTap)
            }
        } else {
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "move", let x = Double(parts[1]),
                  let y = Double(parts[2]), abs(x) <= 4096, abs(y) <= 4096 else { return }
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: point.x + x, y: point.y + y),
                    mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        #else
        if line == "ready", !paired {
            paired = true
            status = "Connected"
            if mode == .normal { startMotion() }
        }
        #endif
    }
}
