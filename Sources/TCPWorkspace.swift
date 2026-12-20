import SwiftUI
import AppKit
import UniformTypeIdentifiers

// UI-only building blocks for the TCP workspace.
enum TCPStyle {
    static let blue = Color(red: 0.38, green: 0.75, blue: 1.0)
    static let primary = Color(red: 0.10, green: 0.39, blue: 0.85)
    static let line = Color.white.opacity(0.105)
    static let subtle = Color.white.opacity(0.68)
    static let panel = Color(red: 0.091, green: 0.107, blue: 0.161)
    static let inset = Color.black.opacity(0.22)
}

struct TCPAction: ButtonStyle {
    enum Kind { case standard, primary, simple, stop }
    var kind: Kind = .standard
    var compact = false
    @Environment(\.isEnabled) private var enabled

    init(_ kind: Kind = .standard, compact: Bool = false) {
        self.kind = kind; self.compact = compact
    }
    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed,
             enabled: enabled, kind: kind, compact: compact)
    }
    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed, enabled: Bool
        let kind: Kind
        let compact: Bool
        @State private var hovered = false
        private var fill: Color {
            if !enabled { return kind == .simple ? .clear : .white.opacity(0.055) }
            switch kind {
            case .primary: return TCPStyle.primary
            case .stop: return .red.opacity(0.14)
            case .simple: return .clear
            case .standard: return .white.opacity(0.085)
            }
        }
        var body: some View {
            label
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(!enabled ? Color.white.opacity(0.44) :
                    (kind == .stop ? Color(red: 1, green: 0.58, blue: 0.55) : .white))
                .lineLimit(1)
                .padding(.horizontal, compact ? 9 : 13)
                .frame(height: compact ? 27 : 34)
                .background(fill)
                .background(.white.opacity(hovered && enabled ? 0.09 : 0))
                .overlay(.white.opacity(pressed ? 0.16 : 0))
                .clipShape(RoundedRectangle(cornerRadius: compact ? 7 : 9))
                .overlay(RoundedRectangle(cornerRadius: compact ? 7 : 9)
                    .strokeBorder(kind == .simple ? .clear : TCPStyle.line))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}

struct TCPField: View {
    let label: String
    let hint: String
    @Binding var value: String
    var icon: String? = nil
    var clearable = false
    var mono = false
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon).foregroundStyle(TCPStyle.subtle).accessibilityHidden(true) }
            TextField(label, text: $value, prompt: Text(hint).foregroundColor(.white.opacity(0.46)))
                .labelsHidden().accessibilityLabel(label)
                .textFieldStyle(.plain).font(.system(size: 13, design: mono ? .monospaced : .default))
                .focused($focused).onSubmit(submit)
            if clearable && !value.isEmpty {
                Button { value = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(TCPStyle.subtle).accessibilityLabel("Clear " + label)
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(TCPStyle.inset, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(focused ? TCPStyle.blue : TCPStyle.line, lineWidth: focused ? 1.5 : 1))
    }
}

enum TCPTask: String, CaseIterable {
    case download = "Device files", upload = "Upload", terminal = "Terminal"
    var icon: String {
        switch self {
        case .download: return "folder.fill"
        case .upload: return "arrow.up.circle.fill"
        case .terminal: return "terminal.fill"
        }
    }
}

struct TCPNavItem: View {
    let item: TCPTask
    @Binding var selection: TCPTask
    let detail: String
    let busy: Bool
    @State private var hover = false
    private var selected: Bool { item == selection }
    var body: some View {
        Button { selection = item } label: {
            HStack(spacing: 11) {
                Image(systemName: item.icon).font(.system(size: 19, weight: .medium))
                    .foregroundStyle(selected ? .white : TCPStyle.blue)
                    .frame(width: 23).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.rawValue).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 11.5)).lineLimit(1)
                        .foregroundStyle(.white.opacity(selected ? 0.91 : 0.64))
                }
                Spacer(minLength: 0)
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12).frame(height: 54)
            .background(selected ? TCPStyle.primary : .white.opacity(hover ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .accessibilityLabel(item.rawValue).accessibilityValue(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hover = $0 }
    }
}

// Native Finder artwork without consulting paths from the device.
struct TCPFileIcon: View {
    var name: String
    var folder: Bool
    var size: CGFloat
    var body: some View {
        Image(nsImage: Self.image(folder, name))
            .resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
    private static func image(_ isFolder: Bool, _ name: String) -> NSImage {
        if isFolder { return NSWorkspace.shared.icon(for: .folder) }
        let suffix = (name as NSString).pathExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: suffix) ?? .data)
    }
}

struct TCPPlaceholder: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 32, weight: .regular))
                .foregroundStyle(TCPStyle.blue).padding(.bottom, 4).accessibilityHidden(true)
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(detail).foregroundStyle(TCPStyle.subtle).multilineTextAlignment(.center)
                .lineSpacing(2).frame(maxWidth: 390).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TCPFolderTrail {
    enum Move { case visit, back, forward }
    private(set) var path = ""
    private(set) var previous = [String]()
    private(set) var next = [String]()
    // Update only after a listing arrives, never when someone edits the address.
    mutating func arrived(_ target: String, via move: Move) {
        guard target != path else { return }
        switch move {
        case .visit:
            if !path.isEmpty { previous.append(path) }
            next.removeAll()
        case .back:
            guard target == previous.last else { return }
            previous.removeLast(); next.append(path)
        case .forward:
            guard target == next.last else { return }
            next.removeLast(); previous.append(path)
        }
        path = target
    }
    var parent: String? {
        if path.isEmpty || path == "." || path == "/" { return nil }
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "." : p
    }
    func child(_ name: String) -> String { path == "/" ? "/" + name : path + "/" + name }
}
