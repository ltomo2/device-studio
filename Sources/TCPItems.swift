import SwiftUI

// A local, opt-in tour. An example can never be sent to the transfer model.
enum TCPExample {
    static let root = "/Example"
    private static func folder(_ name: String) -> ListingItem { ListingItem(name: name, kind: "Folder", size: "—") }
    private static func file(_ name: String, _ size: Int) -> ListingItem { ListingItem(name: name, kind: "File", size: String(size)) }
    static func items(_ path: String) -> [ListingItem] {
        switch path {
        case root: return [folder("Documents"), folder("Images"), folder("Projects"),
                           file("Notes.txt", 2140), file("Overview.pdf", 246817), file("Settings.json", 864)]
        case root + "/Documents": return [folder("Archive"), file("Getting started.pdf", 632124), file("Checklist.txt", 1245)]
        case root + "/Documents/Archive": return [file("Previous notes.txt", 1830)]
        case root + "/Images": return [file("Landscape.jpg", 1706611), file("Sketch.png", 283615)]
        case root + "/Projects": return [file("Readme.md", 1501), file("Sample.json", 567)]
        default: return []
        }
    }
}

enum TCPLayout: String, CaseIterable {
    case list, icons
    var description: String { self == .list ? "List view" : "Icon view" }
    var symbol: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

extension ListingItem {
    var isTCPFolder: Bool { kind == "Folder" }
    var displaySize: String {
        guard !isTCPFolder, let bytes = Int64(size), bytes >= 0 else { return "—" }
        return bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

func tcpVisibleItems(_ rows: [ListingItem], query: String, ascending: Bool) -> [ListingItem] {
    let term = clean(query)
    return rows.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }.sorted {
        if $0.isTCPFolder != $1.isTCPFolder { return $0.isTCPFolder }
        return $0.name.localizedStandardCompare($1.name) == (ascending ? .orderedAscending : .orderedDescending)
    }
}

struct TCPItemView: View {
    let item: ListingItem
    let layout: TCPLayout
    let preview: Bool
    @Binding var picked: Bool
    let pick: () -> Void
    let open: () -> Void
    let download: () -> Void
    @State private var hovered = false

    private var check: some View {
        Toggle("Select " + item.name, isOn: $picked)
            .labelsHidden().toggleStyle(.checkbox).accessibilityLabel("Select " + item.name)
            .help(picked ? "Deselect " + item.name : "Select " + item.name)
    }
    private var actions: some View {
        HStack(spacing: 6) {
            if item.isTCPFolder {
                Button("Open", action: open)
                    .buttonStyle(TCPAction(compact: true))
                    .accessibilityLabel("Open folder " + item.name)
                    .help("Open " + item.name)
            }
            Button(action: download) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.to.line").fontWeight(.semibold)
                        .foregroundStyle(preview ? TCPStyle.subtle : TCPStyle.blue)
                    Text("Download…")
                }
            }.buttonStyle(TCPAction(compact: true))
                .accessibilityLabel("Download " + item.name)
                .disabled(preview)
                .help(preview ? "Preview only. Connect a device to download." :
                      (item.isTCPFolder ? "Copy the entire folder to your Mac" : "Copy this file to your Mac"))
        }
    }
    private var title: some View {
        Text(verbatim: item.name).font(.system(size: 13, weight: .medium))
            .lineLimit(layout == .icons ? 2 : 1).truncationMode(.middle).help(item.name)
    }
    private func target<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().contentShape(Rectangle())
            .onTapGesture(count: 2) { if item.isTCPFolder { open() } else { picked = true } }
            .onTapGesture(perform: pick)
            .accessibilityElement(children: .combine)
            .accessibilityHint(item.isTCPFolder ? "Double-click to open" : "Click to select")
    }
    var body: some View {
        Group {
            if layout == .list {
                HStack(spacing: 10) {
                    check
                    target {
                        HStack(spacing: 9) {
                            TCPFileIcon(name: item.name, folder: item.isTCPFolder, size: 29)
                            title
                            Spacer(minLength: 4)
                            Text(item.kind).foregroundStyle(TCPStyle.subtle).frame(width: 58, alignment: .leading)
                            Text(item.displaySize).foregroundStyle(TCPStyle.subtle)
                                .monospacedDigit().frame(width: 78, alignment: .trailing)
                        }.frame(maxWidth: .infinity, minHeight: 42)
                    }
                    actions.frame(width: 176, alignment: .trailing)
                }.padding(.horizontal, 12).frame(height: 48)
            } else {
                VStack(spacing: 6) {
                    target {
                        VStack(spacing: 3) {
                            TCPFileIcon(name: item.name, folder: item.isTCPFolder, size: 54)
                            title
                            Text(item.isTCPFolder ? "Folder" : item.displaySize)
                                .font(.caption).foregroundStyle(TCPStyle.subtle)
                        }.frame(maxWidth: .infinity)
                    }
                    actions
                }.padding(8).overlay(alignment: .topLeading) { check.padding(10) }
            }
        }
        .background(picked ? TCPStyle.primary.opacity(0.35) :
                        Color.white.opacity(hovered ? 0.075 : (layout == .icons ? 0.022 : 0)),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .strokeBorder(picked ? TCPStyle.blue.opacity(0.5) : .clear))
        .onHover { hovered = $0 }
    }
}

struct TCPFileCollection: View {
    let items: [ListingItem]
    let layout: TCPLayout
    let preview: Bool
    @Binding var selected: Set<String>
    @Binding var ascending: Bool
    let open: (String) -> Void
    let download: (String) -> Void

    @State private var anchor: String?

    private func pick(_ index: Int) {
        let name = items[index].name
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor, let from = items.firstIndex(where: { $0.name == anchor }) {
            let range = Set(items[min(from,index)...max(from,index)].map(\.name))
            selected = flags.contains(.command) ? selected.union(range) : range
        } else {
            if flags.contains(.command) {
                if selected.remove(name) == nil { selected.insert(name) }
            } else {
                selected = [name]
            }
            anchor = name
        }
    }
    private var allChecked: Bool { !items.isEmpty && items.allSatisfy { selected.contains($0.name) } }
    private func checkVisible() {
        if allChecked { selected.subtract(items.map(\.name)) }
        else { selected.formUnion(items.map(\.name)) }
    }
    private var header: some View {
        HStack(spacing: 10) {
            Button(action: checkVisible) {
                Image(systemName: allChecked ? "checkmark.square.fill" :
                        (items.contains { selected.contains($0.name) } ? "minus.square.fill" : "square"))
                    .font(.system(size: 15)).frame(width: 16)
            }.accessibilityLabel(allChecked ? "Deselect visible items" : "Select visible items")
                .help(allChecked ? "Deselect visible items" : "Select visible items")
            Button { ascending.toggle() } label: {
                HStack(spacing: 5) {
                    Text("Name")
                    Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2)
                }
            }.help("Sort by name")
            Spacer()
            if layout == .list {
                Text("Kind").frame(width: 58, alignment: .leading)
                Text("Size").frame(width: 78, alignment: .trailing)
                Text("Actions").frame(width: 176, alignment: .trailing)
            } else { Text("\(items.count) " + (items.count == 1 ? "item" : "items")) }
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(TCPStyle.subtle)
        .padding(.horizontal, 18).frame(height: 33).background(.white.opacity(0.04))
    }
    private var cells: some View {
        ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            TCPItemView(item: item, layout: layout, preview: preview,
                picked: Binding(get: { selected.contains(item.name) }, set: { on in
                    if on { selected.insert(item.name); anchor = item.name } else { selected.remove(item.name) }
                }), pick: { pick(index) }, open: { open(item.name) }, download: { download(item.name) })
                .id(item.name)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                if layout == .list {
                    LazyVStack(spacing: 2) { cells }.padding(6)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) { cells }
                        .padding(10)
                }
            }
        }
    }
}
