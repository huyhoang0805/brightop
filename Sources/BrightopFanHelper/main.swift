import BrightopCore
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Runs as root and does one thing: set the fan speed Brightop asks for. The fans go back to macOS
/// when Brightop quits or crashes, when the Mac sleeps, and when this program ends or restarts.
final class Helper: NSObject, NSXPCListenerDelegate, FanHelperProtocol {
    private let client: String
    private let smc: SMC
    private let thermometer = Thermometer()
    private let queue = DispatchQueue(label: "brightop.fan")
    private lazy var timer = DispatchSource.makeTimerSource(queue: queue)
    private var requested: Double?
    private var isAsleep = false
    private var connections = 0
    private var idleSince = Date()
    private var powerPort: io_connect_t = 0

    init(client: String, smc: SMC) {
        self.client = client
        self.smc = smc
        super.init()
    }

    func start() {
        queue.sync { giveBack() }   // a crash may have left the fans at a fixed speed
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(300))
        timer.setEventHandler { [self] in
            if requested != nil, !isAsleep { _ = apply() }   // follows the temperature, and undoes what waking up resets
            if connections == 0, Date().timeIntervalSince(idleSince) > 20 { stop() }
        }
        timer.resume()
        watchSleep()
    }

    func stop() -> Never {
        giveBack()
        exit(0)
    }

    func stopSoon() { queue.async { self.stop() } }

    private func giveBack() {
        requested = nil
        try? smc.setFans(nil)
    }

    private func apply() -> Int32 {
        do {
            let share = FanPolicy.share(requested: requested, temperature: thermometer?.read())
            try smc.setFans(share)
            return share == nil ? FanHelper.noTemperature : 0
        } catch {
            requested = nil
            try? smc.setFans(nil)
            return (error as? SMC.Failure)?.code ?? -1
        }
    }

    // MARK: Requests

    func setFans(_ share: Double, reply: @escaping (Int32) -> Void) {
        queue.async { [self] in
            guard share.isFinite, share >= 0 else {
                requested = nil
                do { try smc.setFans(nil); reply(0) } catch { reply((error as? SMC.Failure)?.code ?? -1) }
                return
            }
            requested = min(1, share)
            reply(apply())
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement("cdhash H\"\(client)\"")
        connection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [self] in
            queue.async { [self] in
                connections -= 1
                if connections == 0 { giveBack(); idleSince = Date() }
            }
        }
        queue.sync { connections += 1 }
        connection.resume()
        return true
    }

    // MARK: Sleep

    private func watchSleep() {
        var port: IONotificationPortRef?, notifier = io_object_t()
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerPort = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            let helper = Unmanaged<Helper>.fromOpaque(context!).takeUnretainedValue()
            switch message {   // macros from IOMessage.h that Swift cannot see
            case 0xE000_0280:   // kIOMessageSystemWillSleep
                helper.queue.sync { helper.isAsleep = true; try? helper.smc.setFans(nil) }
                IOAllowPowerChange(helper.powerPort, Int(bitPattern: argument))
            case 0xE000_0270:   // kIOMessageCanSystemSleep
                IOAllowPowerChange(helper.powerPort, Int(bitPattern: argument))
            case 0xE000_0300:   // kIOMessageSystemHasPoweredOn; the next tick sets the speed again
                helper.queue.async { helper.isAsleep = false }
            default: break
            }
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, DispatchQueue.main) }
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 2, arguments[1].count == 40, arguments[1].allSatisfy(\.isHexDigit), let smc = SMC() else {
    FileHandle.standardError.write(Data("usage: \(FanHelper.name) <code hash of Brightop>\n".utf8))
    exit(64)
}
let helper = Helper(client: arguments[1], smc: smc)
helper.start()

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { helper.stopSoon() }
termination.resume()

let listener = NSXPCListener(machServiceName: FanHelper.name)
listener.delegate = helper
listener.resume()
dispatchMain()
