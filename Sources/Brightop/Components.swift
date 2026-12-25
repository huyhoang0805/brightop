import BrightopCore
import SwiftUI

enum Severity {
    case normal, warning, critical

    var fill: Color {
        switch self {
        case .normal: return Color(light: 0x257DE0, dark: 0x338CED)
        case .warning: return Color(light: 0xFBB315, dark: 0xFBB315)
        case .critical: return Color(light: 0xDC3C3D, dark: 0xDC3C3D)
        }
    }

    static func of(_ value: Double, warning: Double, critical: Double) -> Severity {
        value >= critical ? .critical : value >= warning ? .warning : .normal
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum Format {
    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(.current))
    }

    /// RAM in binary units, like Activity Monitor.
    static func memory(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        return gigabytes >= 1 ? "\(number(gigabytes)) GB" : "\(number(gigabytes * 1024, digits: 0)) MB"
    }

    /// Disk in decimal units, like Finder.
    static func disk(_ bytes: Int64) -> String { "\(number(Double(bytes) / 1e9, digits: 0)) GB" }

    /// Files in decimal units, like Finder.
    static func size(_ bytes: Int64) -> String {
        if bytes >= 1_000_000_000 { return "\(number(Double(bytes) / 1e9)) GB" }
        return bytes >= 1_000_000 ? "\(number(Double(bytes) / 1e6, digits: 0)) MB" : bytes > 0 ? L("under 1 MB") : "0 MB"
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond >= 1e6 ? "\(number(bytesPerSecond / 1e6)) MB/s" : "\(number(bytesPerSecond / 1e3, digits: 0)) KB/s"
    }

    static func tokens(_ count: Int) -> String {
        switch count {
        case 1_000_000_000...: return "\(number(Double(count) / 1e9))B"
        case 1_000_000...: return "\(number(Double(count) / 1e6))M"
        case 1_000...: return "\(number(Double(count) / 1e3))K"
        default: return "\(count)"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds)) / 60
        if minutes < 1 { return L("under 1 min") }
        if minutes < 60 { return L("\(minutes) min") }
        if minutes < 48 * 60 { return L("\(minutes / 60) hr") }
        return L("\(minutes / 1440) days")
    }

    /// "claude-opus-5-6" -> "Opus 5.6"
    static func model(_ id: String) -> String {
        var parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
        if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }
        guard let family = parts.first, Int(family) == nil else { return id }
        return ([family.capitalized] + [parts.dropFirst().joined(separator: ".")]).joined(separator: " ")
    }
}

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let trailing { Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
    }
}

struct CapsuleSlider: View {
    let label: String
    let icon: String
    let value: Double
    let onChange: (Double) -> Void
    private let height: CGFloat = 22

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geometry in
                let travel = geometry.size.width - height
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.14))
                    Capsule().fill(.white).frame(width: height + travel * value)
                        .shadow(color: .black.opacity(0.2), radius: 1)
                    Image(systemName: icon).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.6)).frame(width: height)
                    Circle().fill(.white).overlay(Circle().strokeBorder(Color.black.opacity(0.18)))
                        .frame(width: height, height: height)
                        .offset(x: travel * value)
                        .opacity(value > 0.08 ? 1 : 0)   // would cover the icon
                }
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    onChange(min(1, max(0, (drag.location.x - height / 2) / travel)))
                })
            }
            .frame(height: height)
            Text(Format.percent(value)).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: onChange), in: 0...1) { Text(label) }
        }
    }
}

struct Meter: View {
    let value: Double
    var severity = Severity.normal

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(severity.fill.opacity(0.22))
                .overlay(alignment: .leading) {
                    Capsule().fill(severity.fill)
                        .frame(width: max(value > 0 ? 6 : 0, geometry.size.width * min(1, max(0, value))))
                }
        }
        .frame(height: 6)
    }
}

struct Tile<Footer: View>: View {
    let label: String
    let value: String
    let detail: String
    var alert: String?
    var severity = Severity.normal
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if let alert {
                    Label(alert, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(AlertLabel(color: severity.fill))
                }
            }
            Text(value).font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            footer.frame(height: 22)
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct AlertLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
        .font(.system(size: 10))
    }
}

/// CPU over the last three minutes on a fixed 0-100% scale, placed by time because samples
/// are further apart while the panel is closed.
struct Sparkline: View {
    let points: [CPUPoint]
    let window: Double
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geometry in
            let newest = points.last?.at ?? 0
            let place = { (point: CPUPoint) in
                CGPoint(x: geometry.size.width * (1 - (newest - point.at) / window),
                        y: 1 + (geometry.size.height - 2) * (1 - point.value))
            }
            let line = points.map(place)
            ZStack(alignment: .topLeading) {
                if line.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: line[0].x, y: geometry.size.height))
                        line.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height))
                    }
                    .fill(Severity.normal.fill.opacity(0.15))
                    Path { $0.addLines(line) }
                        .stroke(Severity.normal.fill, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
                if let hovered, points.indices.contains(hovered) {
                    Rectangle().fill(Color.secondary).frame(width: 1).offset(x: line[hovered].x)
                    Text(L("\(Format.percent(points[hovered].value)) · \(Int(newest - points[hovered].at)) sec ago"))
                        .font(.system(size: 10)).monospacedDigit().padding(.horizontal, 4).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .windowBackgroundColor)))
                        .fixedSize().offset(y: -18)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case .active(let location) = phase else { hovered = nil; return }
                hovered = line.indices.min { abs(line[$0].x - location.x) < abs(line[$1].x - location.x) }
            }
        }
        .accessibilityHidden(true)
    }
}
