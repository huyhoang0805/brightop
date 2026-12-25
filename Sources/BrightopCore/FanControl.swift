import Foundation

public enum FanPolicy {
    /// From here on a hot chip gets more air than the user asked for, up to full speed.
    static let warm = 75.0, hot = 95.0

    /// The fan speed to use, 0 (lowest) to 1 (highest), or nil to leave the fans to macOS. Without a
    /// temperature nobody would notice the chip getting too hot, so macOS takes over again.
    public static func share(requested: Double?, temperature: Double?) -> Double? {
        guard let requested, requested.isFinite, let temperature else { return nil }
        let floor = (temperature - warm) / (hot - warm)
        return min(1, max(0, requested, floor))
    }
}

/// What the app may ask of the helper that runs as root. Deliberately nothing but fan speed.
@objc public protocol FanHelperProtocol {
    /// `share` runs from 0 to 1; a negative number gives the fans back to macOS.
    /// Answers with an error code, 0 for success.
    func setFans(_ share: Double, reply: @escaping (Int32) -> Void)
}

public enum FanHelper {
    public static let name = "io.github.huyhoang0805.brightop.fan"
    public static let program = "/Library/PrivilegedHelperTools/\(name)"
    public static let plist = "/Library/LaunchDaemons/\(name).plist"
    /// The helper's answer when it cannot tell how hot the chip is and leaves the fans to macOS.
    public static let noTemperature: Int32 = -2

    /// The launchd job. `client` is the fingerprint of the one app the helper answers to. launchd
    /// starts the helper when the app connects; it quits by itself when nobody needs it.
    public static func job(client: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(name)</string>
            <key>ProgramArguments</key><array><string>\(program)</string><string>\(client)</string></array>
            <key>MachServices</key><dict><key>\(name)</key><true/></dict>
            <key>KeepAlive</key><dict><key>Crashed</key><true/></dict>
        </dict>
        </plist>

        """
    }

    /// Run as root after the user typed their password. The program is copied to a place only root
    /// can write to before its checksum is compared, so it cannot be swapped in between.
    public static func installScript(source: String, checksum: String, client: String, root: String = "") -> String {
        let program = root + program, plist = root + plist
        let start = root.isEmpty ? "launchctl bootstrap system \(quoted(plist))" : ":"
        let owner = root.isEmpty ? "chown root:wheel" : ":"
        return """
        set -e
        \(root.isEmpty ? "launchctl bootout system/\(name) 2>/dev/null || true" : ":")
        mkdir -p \(quoted((program as NSString).deletingLastPathComponent)) \(quoted((plist as NSString).deletingLastPathComponent))
        rm -f \(quoted(program)) \(quoted(plist))
        cp \(quoted(source)) \(quoted(program))
        \(owner) \(quoted(program))
        chmod 755 \(quoted(program))
        if ! echo \(quoted("\(checksum)  \(program)")) | shasum -a 256 -c - >/dev/null; then rm -f \(quoted(program)); echo 'Checksum mismatch' >&2; exit 1; fi
        printf %s \(quoted(job(client: client))) > \(quoted(plist))
        \(owner) \(quoted(plist))
        chmod 644 \(quoted(plist))
        \(start)
        """
    }

    public static func removeScript() -> String {
        """
        launchctl bootout system/\(name) 2>/dev/null || true
        rm -f \(quoted(program)) \(quoted(plist))
        """
    }

    /// Quotes text for the shell.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
