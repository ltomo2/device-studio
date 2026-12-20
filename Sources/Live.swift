import SwiftUI
struct ListingItem {
 let name:String,kind:String,size:String
}
func listingRows(_ input:String)->[ListingItem]{
 var rows=[ListingItem]()
 let text=input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").replacingOccurrences(of:"\u{1b}\\[[0-9;?]*[a-zA-Z]",with:"",options:.regularExpression)
 for line in text.split(separator:"\n"){
 let s=clean(String(line))
 if s.isEmpty || s.hasPrefix("total ") || s.hasSuffix(":") || s.hasSuffix("$") || s.hasSuffix("#") || s.hasPrefix("ls:") || s.hasPrefix("ls " ) || s=="ls"{continue}
 let words=s.split(maxSplits:8,whereSeparator:{$0.isWhitespace})
 if words.count==9,words[0].count>=10,let c=words[0].first,"dl-cbsp".contains(c),words[0].dropFirst().prefix(9).allSatisfy({"rwx-stST".contains($0)}){
 let name=String(words[8])
 if name != "." && name != ".." {rows.append(ListingItem(name:name,kind:c=="d" ? "Folder":c=="l" ? "Link":c=="-" ? "File":"Special",size:c=="-" ? String(words[4]):"—"))}
 }else{
 for entry in s.replacingOccurrences(of:"[ \\t]{2,}|\\t",with:"\n",options:.regularExpression).split(separator:"\n") where entry != "." && entry != ".." {
 rows.append(ListingItem(name:String(entry),kind:entry.hasSuffix("/") ? "Folder":"Unknown",size:"—"))
 }
 }
 if rows.count>=3000{break}
 }
 return Array(rows.prefix(3000))
}
func listingTests(){
 let r=listingRows("total 3\r\ndrwxr-xr-x 2 u g 4096 Apr 30 12:30 My Folder\r\n-rw-r--r-- 1 u g 12 Apr 30 12:30 notes.txt\n")
 precondition(r.count==2 && r[0].name=="My Folder" && r[0].kind=="Folder" && r[1].size=="12")
 let items=listingRows("docs/    photo.jpg\tread me.txt")
 precondition(items.count==3 && items[1].kind=="Unknown" && listingRows("").isEmpty)
 print("PASS long, plain, spaced names, empty and CRLF listings")
}
// Only manually submitted terminal text can contain multiple lines. Generated
// requests still use send(_:) with its existing single-line restrictions.
struct TCPDraft {
    let wire: String
    let count: Int
    let problem: String?
    init(_ input: String) {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
                        .replacingOccurrences(of: "\r", with: "\n")
        wire = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        count = wire.utf8.filter { $0 == 10 }.count
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problem = ""
        } else if wire.utf8.count > 8192 || count > 32 {
            problem = "Send up to 32 lines and 8 KiB at once."
        } else if text.unicodeScalars.contains(where: {
            $0.value != 10 && (CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0))
        }) {
            problem = "Remove tabs or hidden control characters."
        } else if text.split(separator: "\n").contains(where: { $0.utf8.count > 2048 }) {
            problem = "A line exceeds 2,048 bytes."
        } else {
            problem = nil
        }
    }
}

class Reader:ObservableObject {
 @Published var text=""
 @Published var reply=""
 @Published var active=false
 @Published var status="Disconnected"
 var proc:Process?
 var writer:FileHandle?
 func stop(){let p=proc;proc=nil;try? writer?.close();writer=nil;if p?.isRunning==true{p?.terminate()};active=false;status="Disconnected"}
 deinit {if proc?.isRunning==true{proc?.terminate()}}
 @discardableResult
 func send(_ s:String) -> Bool {
 guard !s.isEmpty,s.utf8.count<=2048,!s.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else{return false}
 return writeInput(s + "\n")
 }
 func submit(_ draft: TCPDraft) -> Bool {
    guard draft.problem == nil else { return false }
    return writeInput(draft.wire)
 }
 private func writeInput(_ wire: String) -> Bool {
    guard active, let w = writer else { return false }
    do {
        try w.write(contentsOf: Data(wire.utf8))
        reply = ""
        text = String((text + "\n› " + wire).suffix(131072))
        return true
    } catch {
        stop()
        status = "Send interrupted. Check the device before resending."
        return false
    }
 }
 func start(_ host:String,_ port:String){
 guard rawCommand(host,port) != nil else{return}
 stop()
 let p=Process(),pipe=Pipe(),input=Pipe(),errors=Pipe()
 p.executableURL=URL(fileURLWithPath:"/usr/bin/nc");p.arguments=["-v","-G","8",clean(host),clean(port)]
 p.standardInput=input;p.standardOutput=pipe;p.standardError=errors
 do{try p.run()}catch{status=error.localizedDescription;return}
 proc=p;writer=input.fileHandleForWriting;active=true;text="";reply="";status="Opening "+host+":"+port+" …"
 DispatchQueue.global().async { [weak self] in
 while true {
 let d=errors.fileHandleForReading.availableData
 if d.isEmpty {break}
 let line=String(decoding:d,as:UTF8.self)
 DispatchQueue.main.async { [weak self] in if let me=self,me.proc===p{me.status=clean(line);me.text+=line} }
 }
 }
 DispatchQueue.global().async { [weak self] in
 while true {
 let d=pipe.fileHandleForReading.availableData
 if d.isEmpty {break}
 let s=String(decoding:d,as:UTF8.self)
 DispatchQueue.main.async { [weak self] in if let me=self,me.proc===p {
 me.text=String((me.text+s).suffix(131072));me.reply=String((me.reply+s).suffix(65536))
 }}
 }
 p.waitUntilExit()
 DispatchQueue.main.async { [weak self] in if let me=self,me.proc===p {me.stop();me.status=p.terminationStatus==0 ? "Connection ended.":"Connection failed or closed. See Raw text."} }
 }
 }
}
struct LivePane: View {
    @AppStorage("plainHost") private var host = ""
    @AppStorage("plainPort") private var port = "2222"
    @AppStorage("tcpTransferMacAddress") private var macAddress = ""
    @ObservedObject var reader: Reader
    @StateObject private var upload = TCPUpload()
    @StateObject private var download = TCPDownload()
    @State private var task = TCPTask.download
    @FocusState private var editingMac: Bool
    @State private var addressNeeded = false
    @State private var confirmDisconnect = false
    @AppStorage("savedProfiles") private var saved = ""
    private struct Presets: Identifiable {
        let id = UUID()
        let entries: [TCPBookmark]
    }
    private struct Interfaces: Identifiable {
        let id = UUID()
        let entries: [TCPInterface]
    }
    @State private var presets: Presets?
    @State private var choices: [TCPInterface] = []
    @State private var localInterfaces: Interfaces?
    @State private var addressNote = ""
    @State private var filledIP = ""

    private var busy: Bool { download.running || upload.running }
    private var validDevice: Bool { rawCommand(host, port) != nil }
    private var connectedLabel: String {
        guard reader.active else { return "Disconnected" }
        return reader.status.hasPrefix("Opening ") ? "Opening…" : "Session open"
    }
    private func connect() {
        if reader.active {
            if busy { confirmDisconnect = true } else { reader.stop() }
        } else if validDevice { reader.start(host, port) }
    }
    private func pick(_ item: TCPInterface) {
        guard !busy else { return }
        filledIP = item.address; macAddress = item.address
        editingMac = false; addressNeeded = false; localInterfaces = nil
        addressNote = "From \(item.name). Check that the device can reach this address."
    }

    private func autofill() {
        guard !busy else { return }
        choices = TCPInterface.available()
        if let match = TCPInterface.preferred(for: clean(host), in: choices) {
            pick(match)
        } else if choices.isEmpty {
            filledIP = ""
            addressNeeded = true
            addressNote = "No active Mac IPv4. Join the device’s network, then click Auto-fill."
            editingMac = true
        } else {
            localInterfaces = Interfaces(entries: choices)
        }
    }

    private var presetButton: some View {
        Button("Saved", systemImage: "bookmark") {
            let previous = UserDefaults.standard.persistentDomain(forName: "local.devicestudio.tcpdownloadcopy") ?? [:]
            presets = Presets(entries: TCPBookmark.choices(saved: saved, previous: previous))
        }
        .buttonStyle(TCPAction()).disabled(reader.active)
        .help("Fill address and port without connecting")
        .popover(item: $presets, arrowEdge: .bottom) { snapshot in
            let bookmarks = snapshot.entries
            VStack(alignment: .leading, spacing: 10) {
                Text("Device presets").font(.headline)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(bookmarks.indices, id: \.self) { i in
                            let item = bookmarks[i]
                            Button {
                                guard !reader.active else { return }
                                host = item.host; port = item.port; presets = nil
                            } label: {
                                HStack {
                                    Text(item.display).monospaced().lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(item.label).font(.caption).foregroundStyle(TCPStyle.subtle)
                                }
                            }.buttonStyle(TCPAction()).help(item.display)
                        }
                    }
                }.frame(height: CGFloat(min(5, bookmarks.count)) * 38)
                Text("Save TCP addresses in Devices. Choose a preset to fill both fields without connecting.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(16).frame(width: 320)
        }
    }

    private var thisMac: some View {
        HStack(spacing: 5) {
            Text("This Mac").font(.headline)
            Spacer(minLength: 0)
            Button("Auto-fill", action: autofill).buttonStyle(TCPAction(compact: true))
                .accessibilityLabel("Auto-fill Mac IPv4 address")
                .help("Use a local IPv4 address from this Mac")
                .popover(item: $localInterfaces, arrowEdge: .trailing) { snapshot in
                    let options = snapshot.entries
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Choose a local address").font(.headline)
                        Text("Use the connection this device can reach.").foregroundStyle(.secondary)
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(options, id: \.address) { item in
                                    Button { pick(item) } label: {
                                        HStack {
                                            Text(item.address).monospaced()
                                            Spacer()
                                            Text(item.name).foregroundStyle(TCPStyle.subtle)
                                        }
                                    }.buttonStyle(TCPAction())
                                }
                            }
                        }.frame(height: CGFloat(min(5, options.count)) * 38)
                    }.padding(16).frame(width: 285)
                }
            if choices.count > 1 {
                Button {
                    choices = TCPInterface.available()
                    if !choices.isEmpty { localInterfaces = Interfaces(entries: choices) }
                    else { addressNeeded = true; addressNote = "Join the device’s network, then click Auto-fill." }
                } label: {
                    Image(systemName: "chevron.down").font(.caption)
                }.buttonStyle(.plain).accessibilityLabel("Choose another Mac address").help("All local addresses")
            }
        }.disabled(busy)
    }

    // The control connection and the receiver are independent. Never silently
    // substitute a different interface for an address selected by the user.
    private func transferIP() -> String? {
        let list = TCPInterface.available()
        let current = clean(macAddress)
        if !busy, let match = TCPInterface.replacement(for: current, host: clean(host), in: list) {
            pick(match)
            return checkedIP(match.address, in: list)
        }
        return checkedIP(current, in: list)
    }

    private func checkedIP(_ ip: String, in list: [TCPInterface]) -> String? {
        choices = list
        let problem = ip == clean(host) && !ip.isEmpty
            ? "That’s the device IP. Click Auto-fill for this Mac’s address."
            : TCPInterface.problem(ip, in: list)
        if let problem {
            addressNeeded = true
            addressNote = problem
            editingMac = false
            return nil
        }
        let interface = list.first { $0.address == ip }
        addressNeeded = false
        editingMac = false
        filledIP = ip
        addressNote = "Bind OK: \(ip) on \(interface?.name ?? "Mac"). Device reachability not tested."
        return ip
    }

    var body: some View {
        VStack(spacing: 0) {
            connection
            if !validDevice || (!reader.active && reader.status != "Disconnected") {
                HStack {
                    Label(validDevice ? reader.status : "Check the device address and enter a port from 1 to 65535.",
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    if validDevice { Button("View terminal") { task = .terminal }.buttonStyle(TCPAction(compact: true)) }
                }.font(.callout).padding(.horizontal, 20).padding(.bottom, 12)
            }
            Rectangle().fill(TCPStyle.line).frame(height: 1)
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(TCPStyle.line).frame(width: 1)
                // Each view remains mounted so switching tasks preserves in-flight state,
                // selection and unsent drafts. Hidden panes have no interactive controls.
                ZStack {
                    TCPDownloadView(reader: reader, download: download, address: macAddress,
                                    visible: task == .download, checkedIP: transferIP)
                    if task == .upload {
                        TCPUploadView(reader: reader, upload: upload, address: macAddress,
                                      checkedIP: transferIP)
                    }
                    TCPTerminalView(reader: reader, visible: task == .terminal)
                }
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TCPStyle.panel)
            }
        }
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 17))
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(TCPStyle.line))
        .tint(.blue)
        .onChange(of: task) { _, _ in
            addressNeeded = false; editingMac = false
        }
        .onChange(of: reader.active) { _, active in
            if active && !busy {
                choices = TCPInterface.available()
                if clean(macAddress).isEmpty || !choices.contains(where: { $0.address == clean(macAddress) }) {
                    addressNeeded = true
                    addressNote = "Check this Mac’s address. Click Auto-fill on the device network."
                } else {
                    addressNeeded = false
                    addressNote = ""
                }
            }
            if !active {
                if upload.running { upload.cancel() }
                if download.running { download.cancel() }
            }
        }
        .alert("Disconnect and stop the transfer?", isPresented: $confirmDisconnect) {
            Button("Keep session", role: .cancel) {}
            Button("Disconnect", role: .destructive) { reader.stop() }
        } message: { Text("A file that is still transferring may be incomplete.") }
    }

    private var connection: some View {
        HStack(alignment: .center, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "network").font(.system(size: 26)).foregroundStyle(TCPStyle.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("TCP session").font(.system(size: 16, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(reader.active ? accent : Color.gray).frame(width: 7, height: 7)
                        Text(connectedLabel).font(.system(size: 12)).foregroundStyle(TCPStyle.subtle)
                    }.help(reader.status)
                }
            }.frame(width: 202, alignment: .leading)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Device address").font(.callout.weight(.medium))
                    TCPField(label: "Device address", hint: "Hostname or IP address", value: $host,
                             mono: true).disabled(reader.active)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Port").font(.callout.weight(.medium))
                    TCPField(label: "Device port", hint: "Port", value: $port, mono: true)
                        .frame(width: 88).disabled(reader.active)
                }
                presetButton
                Button(action: connect) {
                    Label(reader.active ? "Disconnect" : "Connect",
                          systemImage: reader.active ? "stop.circle" : "bolt.horizontal.fill")
                        .frame(minWidth: 96)
                }.buttonStyle(TCPAction(reader.active ? .stop : .primary))
                    .disabled(!reader.active && !validDevice)
            }
        }.padding(.horizontal, 20).padding(.vertical, 15)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Workspace").font(.callout.weight(.semibold)).foregroundStyle(TCPStyle.subtle)
                .padding(.leading, 10).padding(.bottom, 5)
            TCPNavItem(item: .download, selection: $task,
                       detail: download.running ? (download.bytes == 0 ? download.phase :
                         ByteCountFormatter.string(fromByteCount: download.bytes, countStyle: .file) + " received") : "Browse & download",
                       busy: download.running)
            TCPNavItem(item: .upload, selection: $task,
                       detail: upload.running ? (upload.ready ? "Server ready" :
                         "\(Int(upload.progress * 100))% served") : "Send a .sh file", busy: upload.running)
            TCPNavItem(item: .terminal, selection: $task, detail: "Commands & replies", busy: false)
            Divider().padding(.horizontal, 6).padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 8) {
                thisMac
                Text("Mac IPv4 address").font(.callout).foregroundStyle(TCPStyle.subtle)
                TextField("Mac IPv4 address", text: $macAddress, prompt: Text("e.g. 192.168.1.20"))
                    .labelsHidden().accessibilityLabel("Mac IPv4 address").textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced)).focused($editingMac)
                    .frame(height: 34).padding(.horizontal, 9)
                    .background(TCPStyle.inset, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                        editingMac ? TCPStyle.blue : (addressNeeded ? .orange : TCPStyle.line),
                        lineWidth: editingMac ? 1.5 : 1))
                    .disabled(busy)
                    .onChange(of: macAddress) { _, ip in
                        addressNeeded = false
                        if ip != filledIP { addressNote = ""; filledIP = "" }
                    }
                Button("Test IP", systemImage: "checkmark.circle") {
                    _ = checkedIP(clean(macAddress), in: TCPInterface.available())
                }
                    .buttonStyle(TCPAction(compact: true)).disabled(busy)
                    .help("Test a local bind without starting a listener or contacting the device")
                Text(addressNote.isEmpty ? "Use this Mac’s IP on the device network, not the device IP." : addressNote)
                    .font(.caption).foregroundStyle(addressNeeded ? .orange : TCPStyle.subtle)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            }.padding(.horizontal, 9)
            Spacer(minLength: 10)
            Label {
                Text("Unencrypted TCP\nDon’t send passwords.").font(.caption).lineSpacing(2)
                    .foregroundStyle(TCPStyle.subtle)
            } icon: { Image(systemName: "lock.open").foregroundStyle(.orange) }
                .padding(.horizontal, 9)
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .frame(width: 224).frame(maxHeight: .infinity)
    }
}

private struct TCPTerminalView: View {
    @ObservedObject var reader: Reader
    let visible: Bool
    @State private var entry = ""
    @State private var query = ""
    @State private var listing = false
    @State private var pasted: String?
    @State private var folders = false
    @State private var follow = true

    private var composer: some View {
        let draft = TCPDraft(entry)
        let hint = draft.problem ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                TextEditor(text: $entry)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden).autocorrectionDisabled()
                    .accessibilityLabel("Commands")
                    .frame(minHeight: 55, idealHeight: 74, maxHeight: 100)
                    .padding(7)
                    .background(TCPStyle.inset, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(TCPStyle.line))
                Button(draft.count > 1 ? "Send \(draft.count) lines" : "Send", systemImage: "paperplane.fill") {
                    guard reader.submit(TCPDraft(entry)) else { return }
                    pasted = nil
                    entry = ""
                }
                .buttonStyle(TCPAction(.primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!reader.active || draft.problem != nil)
            }
            Text(hint.isEmpty ? "Return adds a line. ⌘Return sends all lines together." : hint)
                .font(.caption).foregroundStyle(hint.isEmpty ? TCPStyle.subtle : Color.orange)
        }
    }
    var body: some View {
        if visible {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Terminal").font(.title2.bold())
                    Spacer()
                    Picker("Display", selection: $listing) {
                        Text("Raw text").tag(false)
                        Text("Listing preview").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 218)
                }
                HStack {
                    if listing {
                        TCPField(label: "Filter names", hint: "Filter names", value: $query,
                                 icon: "magnifyingglass", clearable: true)
                        Toggle("Folders only", isOn: $folders).toggleStyle(.checkbox)
                    } else {
                        Text(reader.status).font(.callout).foregroundStyle(TCPStyle.subtle)
                            .lineLimit(1).truncationMode(.middle).help(reader.status)
                        Spacer()
                        Toggle("Follow output", isOn: $follow).toggleStyle(.checkbox)
                    }
                    if pasted != nil && listing {
                        Button("Live reply") { pasted = nil }.buttonStyle(TCPAction(compact: true))
                    }
                    Button("Paste listing", systemImage: "clipboard") {
                        if let s = NSPasteboard.general.string(forType: .string) {
                            pasted = String(s.prefix(65536)); listing = true
                        }
                    }.buttonStyle(TCPAction(compact: true))
                }
                Group {
                    if listing { listingPreview } else { output }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TCPStyle.line))
                if listing {
                    Text((pasted == nil ? "Latest reply" : "Pasted text • nothing sent") +
                         "  ·  Up to 3,000 items from 65,536 characters. Check Raw text for errors.")
                        .font(.caption).foregroundStyle(TCPStyle.subtle)
                }
                composer
            }
        }
    }
    @ViewBuilder private var output: some View {
        if reader.text.isEmpty {
            TCPPlaceholder(symbol: "terminal", title: reader.active ? "Waiting for output" : "No session open",
                           detail: "Commands and device replies appear here. You can preview a pasted listing offline.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: reader.text).textSelection(.enabled)
                            .font(.system(size: 13, design: .monospaced)).lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("lastLine")
                    }.padding(14)
                }
                .onAppear { if follow { proxy.scrollTo("lastLine", anchor: .bottom) } }
                .onChange(of: reader.text) { _, _ in if follow { proxy.scrollTo("lastLine", anchor: .bottom) } }
                .onChange(of: follow) { _, on in if on { proxy.scrollTo("lastLine", anchor: .bottom) } }
            }
        }
    }
    @ViewBuilder private var listingPreview: some View {
        let rows = listingRows(pasted ?? reader.reply).filter {
            (!folders || $0.kind == "Folder") && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        if rows.isEmpty {
            TCPPlaceholder(symbol: "list.bullet.rectangle", title: "No matching items",
                           detail: "Paste a folder listing or check the filters above.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        let row = rows[i]
                        HStack {
                            TCPFileIcon(name: row.name, folder: row.kind == "Folder", size: 24)
                            Text(verbatim: row.name).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Spacer()
                            Text(row.kind).foregroundStyle(TCPStyle.subtle)
                            Text(row.size).monospacedDigit().frame(width: 92, alignment: .trailing)
                            Button("Copy name") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(row.name, forType: .string)
                            }.buttonStyle(TCPAction(compact: true))
                        }.padding(.horizontal, 12).frame(height: 40)
                        Divider()
                    }
                }
            }
        }
    }
}
