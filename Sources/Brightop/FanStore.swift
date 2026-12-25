import AppKit
import BrightopCore
import CryptoKit
import Security

/// Shows fan speed and temperature, and asks the root helper to change the speed. Reading needs no
/// permission; the helper is only installed when the user turns fan control on.
final class FanStore: ObservableObject {
    @Published private(set) var fans: [Fan] = []
    @Published private(set) var temperature: Double?
    /// nil leaves the fans to macOS, otherwise 0 (lowest speed) to 1 (highest).
    @Published private(set) var level: Double?
    @Published private(set) var isHelperReady = false
    @Published private(set) var problem: String?

    private let queue = DispatchQueue(label: "brightop.fans", qos: .utility)
    private let smc = SMC()
    private lazy var thermometer = Thermometer()   // only touched on `queue`
    private var timer: DispatchSourceTimer?
    private var connection: NSXPCConnection?
    private var pending: DispatchWorkItem?

    func panelDidOpen() {
        isHelperReady = Self.isHelperCurrent()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 2, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let fans = self.smc?.fans ?? [], temperature = self.thermometer?.read()
            DispatchQueue.main.async { (self.fans, self.temperature) = (fans, temperature) }
        }
        timer.resume()
        self.timer = timer
    }

    func panelDidClose() {
        timer?.cancel()
        timer = nil
    }

    /// The chip is hot enough that the helper blows harder than asked.
    var isBoosted: Bool {
        guard let level, let share = FanPolicy.share(requested: level, temperature: temperature) else { return false }
        return share > level + 0.01
    }

    func set(_ level: Double?) {
        self.level = level
        problem = nil
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.send(level) }
        pending = work
        // Dragging the slider sends a few updates per second instead of one per pixel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func send(_ level: Double?) {
        let connection = self.connection ?? connect()
        let helper = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            DispatchQueue.main.async { self?.fail(L("The fan helper does not answer. Turn fan control on again.")) }
        } as? FanHelperProtocol
        helper?.setFans(level ?? -1) { [weak self] code in
            guard code != 0 else { return }
            DispatchQueue.main.async {
                self?.fail(code == FanHelper.noTemperature ? L("The chip temperature cannot be read, so macOS keeps control of the fan.")
                           : L("This Mac did not accept the fan speed (code \(Int(code)))."))
            }
        }
    }

    private func fail(_ text: String) {
        level = nil
        problem = text
        connection?.invalidate()
        connection = nil
    }

    /// The helper gives the fans back to macOS as soon as this connection ends, however Brightop ends.
    private func connect() -> NSXPCConnection {
        let connection = NSXPCConnection(machServiceName: FanHelper.name, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.interruptionHandler = { [weak self] in
            DispatchQueue.main.async { if self?.level != nil { self?.fail(L("The fan helper stopped. macOS controls the fan again.")) } }
        }
        connection.resume()
        self.connection = connection
        return connection
    }

    // MARK: Helper

    private static let bundledHelper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/BrightopFanHelper")

    /// The fingerprint of this copy of Brightop. The helper answers to nothing else, so a new
    /// version of the app has to be allowed again.
    private static let fingerprint: String? = {
        var code: SecCode?, still: SecStaticCode?, information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, [], &information) == errSecSuccess,
              let hash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }()

    private static func isHelperCurrent() -> Bool {
        guard let fingerprint, let job = NSDictionary(contentsOfFile: FanHelper.plist),
              (job["ProgramArguments"] as? [String])?.last == fingerprint else { return false }
        return FileManager.default.contentsEqual(atPath: bundledHelper.path, andPath: FanHelper.program)
    }

    static var isHelperInstalled: Bool { FileManager.default.fileExists(atPath: FanHelper.plist) }

    func install() {
        guard let fingerprint = Self.fingerprint, let program = try? Data(contentsOf: Self.bundledHelper) else {
            problem = L("This copy of Brightop has no fan helper. Build it with build.sh.")
            return
        }
        let checksum = SHA256.hash(data: program).map { String(format: "%02x", $0) }.joined()
        runAsRoot(FanHelper.installScript(source: Self.bundledHelper.path, checksum: checksum, client: fingerprint),
                  reason: L("Brightop wants to install its fan helper."))
    }

    func uninstall() {
        fail("")
        problem = nil
        runAsRoot(FanHelper.removeScript(), reason: L("Brightop wants to remove its fan helper."))
    }

    /// macOS itself asks for the password; Brightop never sees it.
    private func runAsRoot(_ script: String, reason: String) {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \(quoted(script)) with prompt \(quoted(reason)) with administrator privileges")?
            .executeAndReturnError(&error)
        isHelperReady = Self.isHelperCurrent()
        let cancelled = -128
        if let error, error[NSAppleScript.errorNumber] as? Int != cancelled {
            problem = error[NSAppleScript.errorMessage] as? String
        }
    }
}
