import BrightopCore
import SwiftUI

struct StorageView: View {
    @ObservedObject var storage: StorageStore
    @ObservedObject var folders: FolderStore
    @State var showsFolders = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                DiskBar(overview: storage.overview)
                Picker("", selection: $showsFolders) {
                    Text(L("Clean up")).tag(false)
                    Text(L("What takes space")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            if showsFolders { FolderList(folders: folders) } else { CleanupList(storage: storage) }
        }
        .frame(minWidth: 680, minHeight: 520)
    }
}

// MARK: Disk

private struct DiskBar: View {
    let overview: DiskOverview

    private var parts: [(name: String, bytes: Int64, color: Color, help: String)] {
        [(L("Apps and files"), overview.data, Color(light: 0x257DE0, dark: 0x338CED), L("Apps, your files and all caches")),
         (L("Swap"), overview.swap, Color(light: 0xF47230, dark: 0xE76624), L("Memory macOS moved to disk because RAM is full")),
         ("macOS", overview.system, Color(light: 0x00B894, dark: 0x00A888), L("The system itself and its updates"))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("\(Format.size(overview.free)) free")).font(.system(size: 20, weight: .semibold))
                Text(L("of \(Format.disk(overview.total))")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.name) { part in
                        Rectangle().fill(part.color).help("\(part.name): \(Format.size(part.bytes))")
                            .frame(width: overview.total == 0 ? 0 : max(2, geometry.size.width * Double(part.bytes) / Double(overview.total)))
                    }
                    Rectangle().fill(Color.primary.opacity(0.1))
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            HStack(spacing: 16) {
                ForEach(parts, id: \.name) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 9, height: 9)
                        Text(part.name).foregroundStyle(.secondary)
                        Text(Format.size(part.bytes)).monospacedDigit()
                    }
                    .help(part.help).accessibilityElement(children: .combine)
                }
            }
            .font(.system(size: 11))
            if overview.swap > 4_000_000_000 {
                Text(L("Swap is memory that did not fit in RAM. Restart the Mac to get most of it back."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Cleaning up

private struct CleanupList: View {
    @ObservedObject var storage: StorageStore
    @State private var isConfirming = false

    var body: some View {
        VStack(spacing: 0) {
            switch storage.phase {
            case .idle:
                Spacer()
                Text(L("Find caches, old build output and large files.")).foregroundStyle(.secondary)
                Button(L("Scan")) { storage.startScan() }.keyboardShortcut(.defaultAction).padding(.top, 8)
                Spacer()
            case .scanning where storage.result.items.isEmpty:
                Spacer()
                ProgressView().controlSize(.small)
                Text(L("Scanning… \(storage.foundSoFar.count) items, \(Format.size(storage.foundSoFar.bytes))"))
                    .monospacedDigit().foregroundStyle(.secondary).padding(.top, 8)
                Text(L("If macOS asks about Desktop, Documents or Downloads, allow it. The scan waits for your answer."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 2)
                Spacer()
            default:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if let report = storage.report { ReportCard(report: report) }
                        if !storage.result.unreadable.isEmpty {
                            AccessNote(text: L("macOS did not let Brightop look into \(storage.result.unreadable.joined(separator: ", ")). Allow it under Files and Folders, then scan again."),
                                       page: "Privacy_FilesAndFolders")
                        }
                        ForEach(CleanupSection.allCases, id: \.self) { section in
                            let items = storage.items(in: section)
                            if !items.isEmpty { SectionBlock(storage: storage, section: section, items: items) }
                        }
                        if !StorageAccess.hasFullDiskAccess {
                            AccessNote(text: L("macOS hides some folders from Brightop, such as the photo analysis cache. Give it Full Disk Access to include them, then reopen Brightop."),
                                       page: "Privacy_AllFiles")
                        }
                    }
                    .padding(16)
                }
                .disabled(storage.phase != .ready)
            }
            Divider()
            footer
        }
        .sheet(isPresented: $isConfirming) { ConfirmSheet(storage: storage) }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 10) {
            switch storage.phase {
            case .scanning, .cleaning:
                ProgressView().controlSize(.small)
                Text(storage.phase == .cleaning ? L("Deleting: \(storage.current)") : L("Scanning… \(storage.foundSoFar.count) items, \(Format.size(storage.foundSoFar.bytes))"))
                    .lineLimit(1).truncationMode(.middle).monospacedDigit()
                Spacer()
                Button(L("Stop")) { storage.stop() }
            default:
                if storage.selection.isEmpty {
                    Text(L("Nothing selected")).foregroundStyle(.secondary)
                } else {
                    Text(L("\(storage.selection.count) selected")).foregroundStyle(.secondary)
                    Text(Format.size(storage.result.freed(byRemoving: storage.selection))).fontWeight(.semibold).monospacedDigit()
                }
                Spacer()
                Button(L("Scan again")) { storage.startScan() }.disabled(storage.phase == .idle)
                Button(L("Clean up…")) { isConfirming = true }.disabled(storage.selection.isEmpty || storage.phase != .ready)
                    .buttonStyle(.borderedProminent)
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SectionBlock: View {
    @ObservedObject var storage: StorageStore
    let section: CleanupSection
    let items: [CleanupItem]
    @State private var showsAll = false
    private let short = 8

    var body: some View {
        // "Select all" leaves out what needs a look first: that is a decision per item.
        let free = items.filter { !$0.isBusy && $0.safety != .review }.map(\.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(section.title).font(.system(size: 13, weight: .semibold))
                Text(Format.size(storage.result.freed(byRemoving: Set(items.map(\.id))))).font(.system(size: 12))
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if !free.isEmpty {
                    let isAllSelected = storage.selection.isSuperset(of: free)
                    Button(isAllSelected ? L("Select none") : L("Select all")) {
                        if isAllSelected { storage.selection.subtract(free) } else { storage.selection.formUnion(free) }
                    }
                    .buttonStyle(.link).font(.system(size: 11))
                }
            }
            .padding(.bottom, 6)
            VStack(spacing: 0) {
                ForEach(showsAll ? items : Array(items.prefix(short))) { item in
                    if item.id != items[0].id { Divider().padding(.leading, 34) }
                    ItemRow(storage: storage, item: item)
                }
                if items.count > short {
                    Divider()
                    Button(showsAll ? L("Show fewer") : L("Show \(items.count - short) more")) { showsAll.toggle() }
                        .buttonStyle(.link).font(.system(size: 11)).padding(8)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var storage: StorageStore
    let item: CleanupItem
    @State private var isOpen = false

    var body: some View {
        let freed = storage.result.freed(byRemoving: item)
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { storage.selection.contains(item.id) }, set: { isOn in
                if isOn { storage.selection.insert(item.id) } else { storage.selection.remove(item.id) }
            }))
            .toggleStyle(.checkbox).labelsHidden().disabled(item.isBusy).accessibilityLabel(item.title)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    SafetyBadge(safety: item.safety)
                }
                Text(item.lastUsed.map { L("\(item.detail) · last changed \(Format.duration(-$0.timeIntervalSinceNow)) ago") } ?? item.detail)
                    .foregroundStyle(.secondary)
                if item.isBusy {
                    note("lock.fill", L("In use by \(item.usedBy.prefix(3).joined(separator: ", ")). Close it, then scan again."))
                } else if let partner = sharingNote(freed) {
                    note("doc.on.doc", partner)
                }
                if isOpen { details }
            }
            .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Format.size(freed)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                if item.footprint.allocated > freed + freed / 5 + 5_000_000 {
                    Text(L("Finder shows \(Format.size(item.footprint.allocated))")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Button { isOpen.toggle() } label: {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                    .frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(L("What gets deleted")).accessibilityLabel(L("What gets deleted"))
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .contextMenu { Button(L("Show in Finder")) { StorageStore.reveal(item.paths) } }
    }

    /// Without this, a copied project would look like a bug: gigabytes on disk that free nothing.
    private func sharingNote(_ freed: Int64) -> String? {
        guard item.footprint.allocated > 2 * freed + 20_000_000, item.commandLine == nil else { return nil }
        let partners = storage.result.partners(of: item)
        if let first = partners.first {
            let together = storage.result.freed(byRemoving: [item.id, first.id])
            if together > 2 * freed + 20_000_000 {
                return L("Shares its data with \(first.title). Deleting both frees \(Format.size(together)).")
            }
        }
        return L("Shares most of its data with other files, so little space comes back.")
    }

    private func note(_ icon: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).font(.system(size: 9)) }.labelStyle(TightLabel())
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let command = item.commandLine { Text("$ \(command)") }
            ForEach(item.paths.prefix(12), id: \.self) { path in
                Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            }
            if item.paths.count > 12 { Text(L("and \(item.paths.count - 12) more folders")) }
            Button(L("Show in Finder")) { StorageStore.reveal(item.paths) }.buttonStyle(.link).font(.system(size: 11)).padding(.top, 2)
        }
        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) { configuration.icon; configuration.title }
    }
}

private struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: look.icon).foregroundStyle(look.color)
            Text(safety.title).foregroundStyle(.secondary)
        }
        .font(.system(size: 10)).fixedSize()
    }

    private var look: (icon: String, color: Color) {
        switch safety {
        case .cache: return ("checkmark.circle.fill", Color(light: 0x008A17, dark: 0x0AAC23))
        case .rebuild: return ("arrow.triangle.2.circlepath.circle.fill", .secondary)
        case .review: return ("exclamationmark.triangle.fill", Severity.warning.fill)
        }
    }
}

struct ConfirmSheet: View {
    @ObservedObject var storage: StorageStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = storage.selectedItems
        let deleted = items.filter { $0.removal != .trash }, trashed = items.filter { $0.removal == .trash }
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Delete \(items.count) items?")).font(.system(size: 15, weight: .semibold))
            if !deleted.isEmpty {
                group(L("Deleted for good, frees about \(Format.size(storage.result.freed(byRemoving: Set(deleted.map(\.id)))))"), deleted)
            }
            if !trashed.isEmpty {
                group(L("Moved to the Trash, \(Format.size(storage.result.freed(byRemoving: Set(trashed.map(\.id))))). Empty the Trash to get the space back."), trashed)
            }
            Text(L("Anything that is in use when its turn comes is kept.")).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(deleted.isEmpty ? L("Move to Trash") : L("Delete"), role: .destructive) { dismiss(); storage.removeSelected() }
            }
        }
        .padding(20).frame(width: 460)
    }

    private func group(_ title: String, _ items: [CleanupItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Text(item.title).lineLimit(1).truncationMode(.middle)
                            // The same project can be here twice, for its build output and its dependencies.
                            if item.section == .builds || item.section == .dependencies {
                                Text(item.detail).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if item.safety != .cache { SafetyBadge(safety: item.safety) }
                            Spacer()
                            Text(Format.size(storage.result.freed(byRemoving: item))).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.system(size: 11))
                    }
                }
                .padding(8)
            }
            .frame(height: min(190, CGFloat(items.count) * 18 + 16))
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
    }
}

private struct ReportCard: View {
    let report: StorageStore.Report

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Freed \(Format.size(report.freed))")).font(.system(size: 13, weight: .semibold))
            if report.trashed > 0 {
                Text(L("\(Format.size(report.trashed)) is in the Trash. Empty the Trash to get the space back.")).foregroundStyle(.secondary)
            }
            ForEach(report.problems, id: \.title) { problem in
                Text(L("Kept \(problem.title): \(problem.reason)")).foregroundStyle(.secondary).lineLimit(3)
            }
            Button(L("Show the log")) { StorageStore.reveal([Remover.defaultLog.path]) }.buttonStyle(.link)
        }
        .font(.system(size: 11)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Severity.normal.fill.opacity(0.12)))
    }
}

private struct AccessNote: View {
    let text: String
    let page: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L("Open Settings")) { StorageStore.openPrivacySettings(page) }.buttonStyle(.link)
        }
        .font(.system(size: 11))
    }
}

// MARK: Folders

private struct FolderList: View {
    @ObservedObject var folders: FolderStore

    private var places: [(name: String, path: String)] {
        [(L("Home"), NSHomeDirectory()), (L("Applications"), "/Applications"), (L("Shared library"), "/Library"),
         (L("Developer tools"), "/opt"), (L("System data"), "/private/var")].filter { access($0.path, F_OK) == 0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(places, id: \.path) { place in Button(place.name) { folders.open(place.path) } }
                } label: { Image(systemName: "internaldrive") }
                    .menuStyle(.borderlessButton).fixedSize().help(L("Places")).accessibilityLabel(L("Places"))
                ForEach(crumbs, id: \.path) { crumb in
                    if crumb.path != crumbs.first?.path { Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.secondary) }
                    Button(crumb.name) { folders.open(crumb.path) }.buttonStyle(.plain).lineLimit(1)
                        .foregroundStyle(crumb.path == folders.folder ? .primary : .secondary)
                }
                Spacer()
                if folders.isMeasuring { ProgressView().controlSize(.small) }
                Button { folders.open(folders.folder, fresh: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help(L("Measure again")).accessibilityLabel(L("Measure again"))
            }
            .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 9)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    let largest = max(1, folders.entries.first?.footprint.share ?? 1)
                    ForEach(folders.entries) { entry in
                        FolderRow(folders: folders, entry: entry, fraction: Double(entry.footprint.share) / Double(largest))
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .onAppear { if folders.entries.isEmpty { folders.open(folders.folder) } }
        .onDisappear { if folders.isMeasuring { folders.close() } }
    }

    private var crumbs: [(name: String, path: String)] {
        let root = places.map(\.path).filter { folders.folder == $0 || folders.folder.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? "/"
        var path = root, crumbs = [(places.first { $0.path == root }?.name ?? "/", root)]
        for part in folders.folder.dropFirst(root.count).split(separator: "/") {
            path += "/\(part)"
            crumbs.append((String(part), path))
        }
        return crumbs
    }
}

private struct FolderRow: View {
    let folders: FolderStore
    let entry: FolderEntry
    let fraction: Double
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isFolder ? "folder.fill" : "doc").foregroundStyle(.secondary).frame(width: 18)
            Text(entry.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if entry.isGuarded {
                Text(L("Needs Full Disk Access")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                Meter(value: fraction).frame(width: 150)
                Text(Format.size(entry.footprint.share)).monospacedDigit().frame(width: 76, alignment: .trailing)
            }
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.secondary).opacity(canOpen ? 1 : 0)
        }
        .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 6)
        .background(Color.primary.opacity(isHovered ? 0.06 : 0))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { if canOpen { folders.open(entry.path) } }
        .contextMenu {
            Button(L("Show in Finder")) { StorageStore.reveal([entry.path]) }
            if FolderSizes.canTrash(entry.path) { Button(L("Move to Trash")) { folders.trash(entry) } }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(canOpen ? .isButton : [])
    }

    private var canOpen: Bool { entry.isFolder && !entry.isGuarded }
}
