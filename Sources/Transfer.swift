import SwiftUI
import AppKit

// SFTP batch arguments are never interpreted by a shell. Restrict remote names so
// the batch language and its globbing cannot reinterpret a displayed entry.
private func safeRemote(_ s: String) -> Bool {
    !s.isEmpty && !s.hasPrefix("-") && s.utf8.count < 1024 && s.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.contains($0) && $0.isASCII || "/._- ".unicodeScalars.contains($0)
    }
}
private func quoted(_ s: String) -> String { "\"" + s + "\"" }
private struct RemoteEntry: Identifiable {
    let name: String
    let directory: Bool
    let size: Int64
    var id: String { name }
}
private func entries(_ output: String, folder: String) -> [RemoteEntry] {
    let pattern = #"^([d-])[rwxStTs-]{9}\s+(?:\d+|\?)\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\S+\s+\S+\s+(.+)$"#
    guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
    return output.components(separatedBy: .newlines).compactMap { line in
        let ns = line as NSString
        guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges == 4 else { return nil }
        let raw = ns.substring(with: m.range(at: 3))
        let prefix = folder == "/" ? "/" : folder + "/"
        guard raw.hasPrefix(prefix) else { return nil }
        let name = String(raw.dropFirst(prefix.count))
        guard name != ".", name != "..", safeRemote(name), !name.contains("/") else { return nil }
        return RemoteEntry(name: name, directory: ns.substring(with: m.range(at: 1)) == "d", size: Int64(ns.substring(with: m.range(at: 2))) ?? 0)
    }.sorted { $0.directory != $1.directory ? $0.directory : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

struct TransferPane: View {
    @AppStorage("address") private var host = ""
    @AppStorage("login") private var login = ""
    @AppStorage("port") private var port = "22"
    @State private var path = "."
    @State private var loadedPath = ""
    @State private var loadedDestination = ""
    @State private var rows = [RemoteEntry]()
    @State private var selected: String?
    @State private var filter = ""
    @State private var back = [String]()
    @State private var forward = [String]()
    @State private var busy = false
    @State private var status = "Connect using SSH settings, then list a folder."
    @State private var history = [String]()
    @State private var preview = ""
    @State private var pendingUpload: URL?
    @State private var confirmUpload = false

    private var valid: Bool { connection(host, login, port, false) != nil && safeRemote(path) }
    private var destinationKey: String { clean(login) + "@" + clean(host) + ":" + clean(port) }
    private var visible: [RemoteEntry] { rows.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) } }
    private var choice: RemoteEntry? { rows.first { $0.name == selected } }
    private func full(_ name: String) -> String { path == "/" ? "/" + name : path + "/" + name }
    private func run(_ batch: String, completion: @escaping (Int32, String) -> Void) {
        guard valid else { status = "Invalid SSH settings or folder path."; return }
        let destination = clean(login) + "@" + (host.contains(":") ? "[" + clean(host) + "]" : clean(host))
        let args = ["-F", "/dev/null", "-oStrictHostKeyChecking=yes", "-oBatchMode=yes", "-oConnectTimeout=10", "-P", clean(port), "-b", "-", destination]
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
            p.arguments = args; p.standardInput = input; p.standardOutput = output; p.standardError = output
            var env = ProcessInfo.processInfo.environment; env["LC_ALL"] = "C"; p.environment = env
            do {
                try p.run()
                try input.fileHandleForWriting.write(contentsOf: Data(batch.utf8))
                try input.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let text = String(decoding: data.prefix(200000), as: UTF8.self)
                DispatchQueue.main.async { busy = false; completion(p.terminationStatus, text) }
            } catch {
                if p.isRunning { p.terminate() }
                DispatchQueue.main.async { busy = false; completion(-1, error.localizedDescription) }
            }
        }
    }
    private func load(_ target: String, record: Bool = true, navigation: Int = 0) {
        guard safeRemote(target) else { status = "Unsupported folder path."; return }
        let target = target == "/" ? target : String(target.reversed().drop(while: { $0 == "/" }).reversed())
        guard !target.isEmpty else { status = "Unsupported folder path."; return }
        let previous = loadedPath.isEmpty ? path : loadedPath
        path = target
        run("ls -la " + quoted(target) + "\n") { code, output in
            if code == 0 {
                if navigation == -1 { if !back.isEmpty { back.removeLast() }; forward.append(previous) }
                else if navigation == 1 { if !forward.isEmpty { forward.removeLast() }; back.append(previous) }
                else if record && target != previous { back.append(previous); forward = [] }
                loadedPath = target
                loadedDestination = destinationKey
                rows = entries(output, folder: target); selected = nil; preview = ""
                status = "Loaded \(rows.count) supported entries. Symlinks and special-character names are omitted." + (output.utf8.count >= 200000 ? " Listing may be truncated." : "")
            } else { path = previous; status = "Listing failed: " + output }
        }
    }
    private func chooseUpload() {
        let p = NSOpenPanel(); p.canChooseDirectories = false; p.allowsMultipleSelection = false
        p.message = "Choose a .sh file to upload."
        guard p.runModal() == .OK, let url = p.url, url.pathExtension.lowercased() == "sh" else { status = "Choose a .sh file."; return }
        guard safeRemote(url.lastPathComponent), !url.lastPathComponent.contains("/"), safeRemote(url.path) else { status = "This file path contains characters unsupported by SFTP batch mode. Move it to a simple path and retry."; return }
        guard !rows.contains(where: { $0.name == url.lastPathComponent }) else { status = "An item with that name is already listed on the device. Upload cancelled."; return }
        pendingUpload = url; confirmUpload = true
    }
    private func upload(_ url: URL) {
        let target = full(url.lastPathComponent)
        run("put " + quoted(url.path) + " " + quoted(target) + "\n") { code, output in
            let result = code == 0 ? "Uploaded " + url.lastPathComponent : "Upload failed: " + output
            status = result; history.insert(result, at: 0)
            if code == 0 { load(path, record: false) }
        }
    }
    private func download(_ entry: RemoteEntry, previewOnly: Bool = false) {
        if previewOnly && (entry.directory || entry.size > 65536) { status = "Preview is limited to files up to 64 KiB."; return }
        var destination: URL?
        if !previewOnly {
            let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
            panel.prompt = "Save here"; panel.message = "Choose a folder for a new copy. Existing files will not be replaced."
            guard panel.runModal() == .OK, let dir = panel.url else { return }
            destination = dir.appendingPathComponent(entry.name)
            guard !FileManager.default.fileExists(atPath: destination!.path) else { status = "A local item with that name already exists."; return }
        }
        let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ds-" + UUID().uuidString)
        do { try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false) }
        catch { status = error.localizedDescription; return }
        // NSTemporaryDirectory can contain characters requiring quoting; batch quoting does not escape wildcards.
        guard safeRemote(temp.path) else { try? FileManager.default.removeItem(at: temp); status = "Temporary path contains unsupported characters."; return }
        let local = temp.appendingPathComponent(entry.name)
        run("get " + (entry.directory ? "-R " : "") + quoted(full(entry.name)) + " " + quoted(local.path) + "\n") { code, output in
            defer { try? FileManager.default.removeItem(at: temp) }
            guard code == 0 else { let result = "Download failed: " + output; status = result; history.insert(result, at: 0); return }
            do {
                if previewOnly {
                    let data = try Data(contentsOf: local, options: .mappedIfSafe)
                    guard data.count <= 65536, let text = String(data: data, encoding: .utf8), !text.contains("\0") else { status = "This file cannot be previewed as UTF-8 text."; return }
                    preview = text; status = "Previewing " + entry.name
                } else if let destination = destination {
                    try FileManager.default.moveItem(at: local, to: destination)
                    let result = "Downloaded " + entry.name + " to " + destination.path
                    status = result; history.insert(result, at: 0)
                }
            } catch { status = "Could not save copy: " + error.localizedDescription; history.insert(status, at: 0) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("SFTP file transfer").font(.title2.bold())
            Text("Uses SSH over TCP with a trusted host key, key-based login and SFTP support. Plain TCP alone has no standard file-transfer protocol.").font(.callout).foregroundStyle(.secondary)
            Text("\(login)@\(host):\(port)").foregroundStyle(accent)
            HStack {
                Button("←") { if let p = back.last { load(p, record: false, navigation: -1) } }.disabled(busy || back.isEmpty)
                Button("→") { if let p = forward.last { load(p, record: false, navigation: 1) } }.disabled(busy || forward.isEmpty)
                Button("↑") { let p = (loadedPath as NSString).deletingLastPathComponent; load(p.isEmpty ? "." : p) }.disabled(busy || loadedPath.isEmpty || loadedPath == "." || loadedPath == "/")
                TextField("Remote folder", text: $path).disabled(busy).onSubmit { if !busy { load(path) } }
                Button("List") { load(path) }.disabled(busy || !valid)
                TextField("Filter", text: $filter).frame(width: 160)
            }
            HStack {
                Button("Upload .sh…") { chooseUpload() }.disabled(busy || !valid || loadedPath != path || loadedDestination != destinationKey)
                Button("Download…") { if let e = choice { download(e) } }.disabled(busy || choice == nil || loadedPath != path || loadedDestination != destinationKey)
                Button("Preview") { if let e = choice { download(e, previewOnly: true) } }.disabled(busy || choice == nil || choice?.directory == true || loadedPath != path || loadedDestination != destinationKey)
                if busy { ProgressView().progressViewStyle(.linear).frame(width: 110); Text("Working…").font(.caption) }
            }
            HSplitView {
                ScrollView { LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(visible) { e in
                        HStack { Image(systemName: e.directory ? "folder.fill" : "doc"); Text(e.name); Spacer(); if !e.directory { Text("\(e.size) B").foregroundStyle(.secondary) } }
                            .padding(4).frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected == e.name ? Color.accentColor.opacity(0.25) : Color.clear)
                            .contentShape(Rectangle()).onTapGesture(count: 2) { if e.directory && !busy && loadedPath == path && loadedDestination == destinationKey { load(full(e.name)) } }
                            .onTapGesture { selected = e.name }
                    }
                }}.frame(minWidth: 220, minHeight: 140)
                ScrollView { Text(preview.isEmpty ? "Select a UTF-8 text file and click Preview." : preview).monospaced().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(minWidth: 180)
            }
            Text(status).font(.caption).textSelection(.enabled)
            DisclosureGroup("Transfer history (this session)") { ScrollView { Text(history.joined(separator: "\n")).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 90) }
        }.alert("Upload file?", isPresented: $confirmUpload) {
            Button("Cancel", role: .cancel) { pendingUpload = nil }
            Button("Upload") { if let u = pendingUpload { upload(u) }; pendingUpload = nil }
        } message: { Text("Uploading can replace a device file with the same name in \(path). Continue?") }
    }
}
