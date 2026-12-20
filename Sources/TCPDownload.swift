import SwiftUI
import AppKit

private func tcpShellQuote(_ value:String)->String {
 "'"+value.replacingOccurrences(of:"'",with:"'\"'\"'")+"'"
}
private func tcpRemotePathOK(_ value:String)->Bool {
 !value.isEmpty && value.utf8.count<=512 && !value.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
}
private func tcpDownloadNameOK(_ value:String)->Bool {
 value != "." && value != ".." && !value.isEmpty && value.utf8.count<=255 && !value.contains("/") && !value.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
}
func tcpIPv4OK(_ value:String)->Bool {
 let parts=value.split(separator:".",omittingEmptySubsequences:false)
 return parts.count==4 && parts.allSatisfy{!$0.isEmpty && $0.allSatisfy(\.isNumber) && Int($0) != nil && Int($0)!<=255} && value != "0.0.0.0" && !value.hasPrefix("127.")
}

final class TCPDownload:ObservableObject {
 @Published var running=false
 @Published var ready=false
 @Published var bytes:Int64=0
 @Published var status="Request a framed folder listing, then select files or folders."
 @Published var command=""
 private var process:Process?
 private var staging:URL?
 private var receiverReportedError = false
 private var awaitingID: UUID?
 var phase: String {
    if bytes > 0 { return "Receiving" }
    if ready { return "Receiver ready" }
    if awaitingID != nil { return "Waiting for data" }
    return receiverReportedError ? "Receiver error" : "Starting receiver…"
 }

 // Receives one gzip archive into private staging, validates every member, then
 // extracts only regular files/directories into a brand-new destination folder.
 private let receiver=#"""
import sys, socket, os, signal, tarfile, pathlib, shutil, unicodedata
address, archive, destination, seconds, token = sys.argv[1:]
connection = None
server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
created = False
# Check the actual destination volume, not the system disk.
RESERVE = 256 * 1024 * 1024
def check_space(required):
 available = shutil.disk_usage(os.path.dirname(archive)).free - RESERVE
 if required > available:
  raise ValueError('Not enough space on the destination volume. Allow room for the archive, extracted files and 256 MiB spare.')
 return min(available, 16 * 1024 * 1024)
def alarm(signum, frame): raise TimeoutError('receiver lifetime expired')
signal.signal(signal.SIGALRM, alarm); signal.alarm(int(seconds))
try:
 server.bind((address, 0)); server.listen(1); server.settimeout(2)
 print('READY %d' % server.getsockname()[1], flush=True)
 while True:
  try: connection, peer = server.accept(); break
  except socket.timeout: continue
 connection.settimeout(10)
 buffer = b''
 def take(count):
  global buffer
  while len(buffer) < count:
   chunk = connection.recv(65536)
   if not chunk: raise ValueError('connection ended during HTTP upload')
   buffer += chunk
  result, buffer = buffer[:count], buffer[count:]
  return result
 def line():
  global buffer
  while b'\r\n' not in buffer:
   if len(buffer) > 65536: raise ValueError('HTTP header line is too long')
   chunk = connection.recv(4096)
   if not chunk: raise ValueError('connection ended in HTTP headers')
   buffer += chunk
  result, buffer = buffer.split(b'\r\n', 1)
  return result
 request = line().decode('ascii')
 parts = request.split(' ')
 if len(parts) != 3 or parts[0] != 'PUT' or parts[1] != '/' + token:
  raise ValueError('unexpected HTTP upload request')
 headers = {}
 while True:
  raw = line()
  if not raw: break
  if b':' not in raw: raise ValueError('invalid HTTP header')
  key, value = raw.split(b':', 1)
  headers[key.strip().lower()] = value.strip().lower()
 if headers.get(b'expect') == b'100-continue':
  connection.sendall(b'HTTP/1.1 100 Continue\r\n\r\n')
 encoding = headers.get(b'transfer-encoding', b'')
 length = headers.get(b'content-length')
 total = 0
 with open(archive, 'xb') as output:
  budget = check_space(0)
  def write_chunk(chunk):
   global total, budget
   if len(chunk) > budget: budget = check_space(len(chunk))
   budget -= len(chunk)
   total += len(chunk); output.write(chunk)
   print('BYTES %d' % total, flush=True)
  if encoding == b'chunked':
   while True:
    size = line().split(b';', 1)[0]
    try: count = int(size, 16)
    except ValueError: raise ValueError('invalid HTTP chunk size')
    if count < 0: raise ValueError('invalid HTTP chunk size')
    if count == 0:
     while line(): pass
     break
    write_chunk(take(count))
    if take(2) != b'\r\n': raise ValueError('invalid HTTP chunk delimiter')
  elif length is not None:
   try: remaining = int(length)
   except ValueError: raise ValueError('invalid HTTP content length')
   if remaining < 0: raise ValueError('invalid HTTP content length')
   while remaining:
    count = min(65536, remaining)
    write_chunk(take(count)); remaining -= count
  else:
   raise ValueError('HTTP upload requires Content-Length or chunked transfer encoding')
 if total == 0: raise ValueError('received an empty stream')
 with tarfile.open(archive, 'r:gz') as bundle:
  members = bundle.getmembers()
  if not members: raise ValueError('archive contains no entries')
  if len(members) > 100000: raise ValueError('archive contains too many entries')
  seen = set(); portable_seen = {}; uncompressed = 0
  for member in members:
   name = member.name
   path = pathlib.PurePosixPath(name)
   parts = path.parts
   normalized = str(path)
   if not name or name.startswith('/') or '..' in parts:
    raise ValueError('unsafe archive path: ' + repr(name))
   if normalized in seen: raise ValueError('duplicate archive path: ' + repr(name))
   for depth in range(1, len(parts) + 1):
    exact_prefix = '/'.join(parts[:depth])
    portable = unicodedata.normalize('NFC', exact_prefix).casefold()
    if portable in portable_seen and portable_seen[portable] != exact_prefix:
     raise ValueError('portable-name collision: ' + repr(name))
    portable_seen[portable] = exact_prefix
   seen.add(normalized)
   if member.isfile():
    if member.size < 0: raise ValueError('negative file size: ' + repr(name))
    uncompressed += member.size
    if uncompressed > 64 * 1024 * 1024 * 1024: raise ValueError('archive expands beyond 64 GiB')
   if member.issym() or member.islnk() or not (member.isdir() or member.isfile()):
    raise ValueError('links and special files are not accepted: ' + repr(name))
  check_space(uncompressed)
  if os.path.lexists(destination): raise FileExistsError('destination already exists')
  os.mkdir(destination, 0o700); created = True
  for member in members:
   path = pathlib.PurePosixPath(member.name)
   target = os.path.join(destination, *path.parts)
   if os.path.commonpath([destination, target]) != destination: raise ValueError('archive path escaped destination')
   if member.isdir():
    if target != destination: os.makedirs(target, mode=0o700, exist_ok=True)
   else:
    parent = os.path.dirname(target); os.makedirs(parent, mode=0o700, exist_ok=True)
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, 'O_NOFOLLOW', 0)
    descriptor = os.open(target, flags, 0o600)
    try:
     source = bundle.extractfile(member)
     if source is None: raise ValueError('could not read archive member: ' + repr(member.name))
     with source, os.fdopen(descriptor, 'wb') as output:
      descriptor = -1; shutil.copyfileobj(source, output, 1024 * 1024)
    finally:
     if descriptor >= 0: os.close(descriptor)
 signal.alarm(0)
 connection.sendall(b'HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
 print('DONE ' + destination, flush=True)
except Exception as error:
 if created: shutil.rmtree(destination, ignore_errors=True)
 if connection:
  try: connection.sendall(b'HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
  except Exception: pass
 print('ERROR ' + str(error), flush=True)
 sys.exit(1)
finally:
 if connection:
  try: connection.close()
  except Exception: pass
 server.close()
"""#

 func cancel() {
  awaitingID = nil
  let p=process;process=nil
  if p?.isRunning==true {p?.terminate()}
  if let s=staging {try? FileManager.default.removeItem(at:s)}
  staging=nil;running=false;ready=false;command=""
  status="Receiver stopped. Any partial staged archive was removed."
 }
 deinit {
  if process?.isRunning==true {process?.terminate()}
  if let s=staging {try? FileManager.default.removeItem(at:s)}
 }

 func begin(address:String,folder:String,rows:[ListingItem],selected:Set<String>,destinationParent:URL) {
  let ip=address.trimmingCharacters(in:.whitespacesAndNewlines)
  guard tcpIPv4OK(ip) else {status="Enter this Mac's reachable IPv4 address (not 0.0.0.0 or loopback).";return}
  guard tcpRemotePathOK(folder) else {status="The loaded device folder is not valid.";return}
  let choices=rows.filter{selected.contains($0.name)}
  guard !choices.isEmpty,choices.count==selected.count,choices.allSatisfy({($0.kind=="File" || $0.kind=="Folder") && tcpDownloadNameOK($0.name)}) else {
   status="Select only files or folders from the completed long-format listing. Links and unknown entries are not accepted.";return
  }
  let formatter=DateFormatter();formatter.dateFormat="yyyy-MM-dd HH-mm-ss"
  let suffix=String(UUID().uuidString.prefix(8))
  let destination=destinationParent.appendingPathComponent("Device Download "+formatter.string(from:Date())+" "+suffix,isDirectory:true)
  guard !FileManager.default.fileExists(atPath:destination.path) else {status="The new destination folder already exists.";return}
  let names=choices.map(\.name).sorted()
  let alert=NSAlert()
  alert.messageText="Download \(names.count) item\(names.count==1 ? "":"s") from the device?"
  alert.informativeText="\(names.prefix(4).joined(separator:", "))\(names.count > 4 ? " and \(names.count-4) more" : "")\nDevice folder: \(folder)\nMac destination: \(destination.path)\nMac receiver: \(ip)\n\nDevice Studio will open a temporary HTTP receiver. Send the generated read-only tar | curl command after the receiver is ready. The device originals are not removed or changed."
  alert.addButton(withTitle:"Start Receiver");alert.addButton(withTitle:"Cancel")
  guard alert.runModal() == .alertFirstButtonReturn else{return}
  if let problem = TCPInterface.problem(ip) {status = "Receiver couldn’t start: " + problem;return}

  let stage=destinationParent.appendingPathComponent(".device-studio-download-"+UUID().uuidString,isDirectory:true)
  do {try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])}
  catch {status="Could not create private staging: \(error.localizedDescription)";return}
  let archive=stage.appendingPathComponent("received.tar.gz")
  let token="DS"+UUID().uuidString.replacingOccurrences(of:"-",with:"")+UUID().uuidString.replacingOccurrences(of:"-",with:"")
  let p=Process(),output=Pipe()
  p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
  p.arguments=["-u","-c",receiver,ip,archive.path,destination.path,"900",token]
  p.standardOutput=output;p.standardError=output
  do {try p.run()} catch {try? FileManager.default.removeItem(at:stage);status="Could not start receiver: \(error.localizedDescription)";return}
  awaitingID = nil
  receiverReportedError = false
  process=p;staging=stage;running=true;ready=false;bytes=0;command="";status="Starting one-shot receiver…"
  DispatchQueue.global(qos:.userInitiated).async { [weak self] in
   var buffer=""
   while true {
    let data=output.fileHandleForReading.availableData
    if data.isEmpty {break}
    buffer+=String(decoding:data,as:UTF8.self)
    while let newline=buffer.firstIndex(of:"\n") {
     let line=String(buffer[..<newline]);buffer.removeSubrange(...newline)
     DispatchQueue.main.async { [weak self] in
      guard let self=self,self.process===p else{return}
      if line.hasPrefix("READY "),let port=Int(line.dropFirst(6)) {
       let relative=names.map{tcpShellQuote("./"+$0)}.joined(separator:" ")
       let command="tar -C \(tcpShellQuote(folder)) -czf - -- \(relative) | curl --fail --silent --show-error --request PUT --upload-file - \(tcpShellQuote("http://\(ip):\(port)/\(token)"))"
       guard command.utf8.count<=2048 else {self.cancel();self.status="The selected paths make the shell command too long. Select fewer items.";return}
       self.command=command;self.ready=true;self.status="Use Send command when the shell is idle, or copy it to run manually. HTTP receiver expires in 15 minutes."
      } else if line.hasPrefix("BYTES "),let amount=Int64(line.dropFirst(6)) {
       self.awaitingID=nil;self.ready=false;self.bytes=amount;self.status="Receiving \(ByteCountFormatter.string(fromByteCount:amount,countStyle:.file))…"
      } else if line.hasPrefix("DONE ") {
       self.ready=false;self.status="Downloaded and safely extracted to "+String(line.dropFirst(5))
      } else if line.hasPrefix("ERROR ") {
       self.awaitingID=nil;self.receiverReportedError = true
       if self.command.isEmpty && TCPInterface.addressLost(line) {
        self.status="Receiver couldn’t start: "+TCPInterface.bindMessage(ip)
       } else if line == "ERROR receiver lifetime expired" && self.bytes == 0 {
        self.status="Receiver timed out waiting for the device. Check that it can reach "+ip+"."
       } else {
        self.status="Download failed: "+String(line.dropFirst(6))
       }
       self.ready=false
      }
     }
    }
   }
   p.waitUntilExit()
   DispatchQueue.main.async { [weak self] in
    guard let self=self,self.process===p else{return}
    self.awaitingID=nil;self.process=nil;self.running=false;self.ready=false;self.command=""
    if let s=self.staging {try? FileManager.default.removeItem(at:s)};self.staging=nil
    if p.terminationStatus != 0 && !self.receiverReportedError {self.status="Receiver exited with code \(p.terminationStatus). No completed download was kept."}
   }
  }
 }
 func send(reader:Reader) {
    guard running, ready else { return }
    guard reader.send(command) else {
        cancel()
        status = "Download request write failed. Check Terminal and reconnect before retrying."
        return
    }
    ready = false
    let id = UUID()
    awaitingID = id
    status = "Written to the local TCP client. Waiting up to 15 seconds for the first byte."
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
        guard let self, self.awaitingID == id, self.running, self.bytes == 0 else { return }
        self.cancel()
        self.status = "No data arrived within 15 seconds. Receiver stopped. Check Terminal before retrying Download."
    }
 }
 func copyCommand() {
  guard ready,!command.isEmpty else{return}
  NSPasteboard.general.clearContents();NSPasteboard.general.setString(command,forType:.string)
  status="Command copied. Run it on the device while this receiver is active."
 }
}

struct TCPDownloadView: View {
    @ObservedObject var reader: Reader
    @ObservedObject var download: TCPDownload
    let address: String
    let visible: Bool
    let checkedIP: () -> String?

    @State private var draft = "."
    @State private var editPath = false
    @State private var lastSaveFolder: URL?
    @State private var trail = TCPFolderTrail()
    @State private var preview = false
    @State private var items: [ListingItem] = []
    @State private var selected = Set<String>()
    @State private var filter = ""
    @State private var ascending = true
    @State private var layout: TCPLayout = .list
    @State private var pending: Request?
    @State private var message = ""
    @State private var showTransfer = false
    @State private var showCommand = false

    private struct Request {
        let path: String
        let move: TCPFolderTrail.Move
        let begin: String
        let end: String
    }
    private var browsing: Bool { (reader.active || preview) && !download.running && pending == nil }
    private var current: Bool { !trail.path.isEmpty && draft == trail.path }
    private var allowDownload: Bool { !preview && current && browsing }
    private var rows: [ListingItem] { tcpVisibleItems(items, query: filter, ascending: ascending) }
    private var countLabel: String {
        let count = selected.count
        let hidden = count - rows.filter { selected.contains($0.name) }.count
        if count == 0 {
            if !clean(filter).isEmpty { return "\(rows.count) of \(items.count) items" }
            return "\(items.count) " + (items.count == 1 ? "item" : "items")
        }
        return "\(count) selected" + (hidden > 0 ? " (\(hidden) hidden)" : "")
    }

    private func reset() {
        preview = false; pending = nil; trail = TCPFolderTrail()
        draft = "."; filter = ""; selected.removeAll(); items = []; editPath = false
        message = ""; showTransfer = download.running
    }

    private func arrive(_ path: String, _ move: TCPFolderTrail.Move, _ result: [ListingItem]) {
        trail.arrived(path, via: move)
        draft = path; items = result; editPath = false
        selected.removeAll(); filter = ""; pending = nil; message = ""
        showTransfer = false
    }

    private func visit(_ target: String, via move: TCPFolderTrail.Move = .visit) {
        guard !download.running, pending == nil else { return }
        if preview {
            guard !reader.active, target == TCPExample.root || target.hasPrefix(TCPExample.root + "/") else { return }
            arrive(target, move, TCPExample.items(target))
            return
        }
        guard reader.active, tcpRemotePathOK(target) else { message = "Check the folder path and TCP session."; return }
        let token=UUID().uuidString.replacingOccurrences(of:"-",with:"")
        let begin="__DS_LIST_BEGIN_"+token+"__",end="__DS_LIST_END_"+token+"__"
        let command="printf '%s\\n' \(tcpShellQuote(begin)); LC_ALL=C ls -la -- \(tcpShellQuote(target)); printf '%s\\n' \(tcpShellQuote(end))"
        guard command.utf8.count<=2048 else { message = "This path is too long. Choose a shorter path."; return }
        message = ""; showTransfer = false
        pending = Request(path: target, move: move, begin: begin, end: end)
        reader.send(command)
        // The timer changes the UI only. It never retries or sends another command.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            if pending?.begin == begin {
                pending = nil
                message = "No complete listing arrived. Check Terminal, then try again."
            }
        }
    }
    private func readListing(_ reply: String) {
        guard let request = pending, reader.active, !preview else { return }
        let lines = reply.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map { clean(String($0)) }
        guard let start = lines.firstIndex(of: request.begin),
              let end = lines[(start + 1)...].firstIndex(of: request.end) else { return }
        let body = lines[(start + 1)..<end]
        if let error = body.first(where: { $0.hasPrefix("ls:") || $0.contains(": ls: ") }) {
            pending = nil; message = error; return
        }
        let parsed = listingRows(body.joined(separator: "\n"))
        var seen = Set<String>()
        let supported = parsed.filter {
            ($0.kind == "Folder" || $0.kind == "File") &&
            tcpDownloadNameOK($0.name) && seen.insert($0.name).inserted
        }
        arrive(request.path, request.move, supported)
    }
    private func chooseDestination(_ names: Set<String>) {
        guard allowDownload, !names.isEmpty else { return }
        guard let ip = checkedIP() else {
            message = "Check the address under This Mac, then retry Download."; return
        }
        let source = trail.path
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        if let lastSaveFolder { panel.directoryURL = lastSaveFolder }
        panel.prompt = "Choose folder"
        panel.message = "Choose where to save \(names.count == 1 ? names.first! : "\(names.count) items"). A new folder will be created on your Mac."
        guard panel.runModal() == .OK, let parent = panel.url,
              reader.active, !preview, source == trail.path else { return }
        lastSaveFolder = parent; message = ""; showCommand = false
        download.begin(address: ip, folder: source, rows: items, selected: names, destinationParent: parent)
        showTransfer = download.running || !download.status.hasPrefix("Request a framed")
    }

    private var heading: some View {
        HStack(spacing: 10) {
            Text("Device files").font(.system(size: 21, weight: .semibold))
            if preview {
                Button("Exit preview") { reset() }.buttonStyle(TCPAction(compact: true))
            }
            Spacer(minLength: 6)
            HStack(spacing: 1) {
                ForEach(TCPLayout.allCases, id: \.self) { choice in
                    Button { layout = choice } label: {
                        Image(systemName: choice.symbol).font(.system(size: 14, weight: .medium))
                            .frame(width: 35, height: 26)
                            .foregroundStyle(layout == choice ? .white : TCPStyle.subtle)
                            .background(Color.white.opacity(layout == choice ? 0.16 : 0),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(choice.description)
                        .accessibilityLabel(choice.description)
                        .keyboardShortcut(choice == .list ? "2" : "1", modifiers: .command)
                        .accessibilityAddTraits(layout == choice ? .isSelected : [])
                }
            }.padding(3).background(TCPStyle.inset, in: RoundedRectangle(cornerRadius: 9))
            TCPField(label: "Search this folder", hint: "Search this folder", value: $filter,
                     icon: "magnifyingglass", clearable: true)
                .frame(width: 210).disabled(trail.path.isEmpty || pending != nil)
        }
    }
    private func nav(_ icon: String, _ title: String, _ target: String?, _ move: TCPFolderTrail.Move) -> some View {
        Button { if let target { visit(target, via: move) } } label: {
            Image(systemName: icon).fontWeight(.medium).frame(width: 10)
        }.buttonStyle(TCPAction(.simple, compact: true))
            .disabled(!browsing || target == nil).accessibilityLabel(title)
            .help(target.map { title + ": " + $0 } ?? title)
    }
    private var showCrumbs: Bool {
        !trail.path.isEmpty && !editPath && (current || preview)
    }
    private var crumbs: [(String,String)] {
        let path = trail.path
        var built = ""
        var parts = [(String,String)]()
        if path.hasPrefix("/") && !preview { parts.append(("/", "/")) }
        for name in path.split(separator: "/") {
            if built.isEmpty && !path.hasPrefix("/") { built = String(name) }
            else { built += "/" + name }
            parts.append((name == "." ? "Current folder" : String(name), built))
        }
        return Array(parts.suffix(3))
    }
    private var pathBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill").foregroundStyle(TCPStyle.blue)
            let parts = crumbs
            ForEach(parts.indices, id: \.self) { index in
                let part = parts[index]
                if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(TCPStyle.subtle) }
                if index == parts.count - 1 {
                    Text(verbatim: part.0).fontWeight(.medium).lineLimit(1)
                        .truncationMode(.middle).layoutPriority(1).help(part.1)
                } else {
                    Button { visit(part.1) } label: {
                        Text(verbatim: part.0).lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.plain).foregroundStyle(TCPStyle.blue)
                        .disabled(!browsing).help("Open " + part.1)
                }
            }
            Spacer(minLength: 0)
            if !preview {
                Button { editPath = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).accessibilityLabel("Edit folder path")
                    .help("Edit folder path").disabled(!browsing)
            }
        }.padding(.horizontal, 11).frame(height: 34)
            .background(TCPStyle.inset, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(TCPStyle.line))
    }
    private var location: some View {
        HStack(spacing: 7) {
            HStack(spacing: 2) {
                nav("chevron.left", "Back", trail.previous.last, .back).keyboardShortcut("[", modifiers: .command)
                nav("chevron.right", "Forward", trail.next.last, .forward).keyboardShortcut("]", modifiers: .command)
                nav("arrow.up", "Parent folder", preview && trail.path == TCPExample.root ? nil : trail.parent, .visit)
            }.padding(3).background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            if showCrumbs {
                pathBar
            } else {
                TCPField(label: "Remote folder", hint: "Remote folder", value: $draft,
                         icon: "folder", mono: true, submit: { if browsing { visit(draft) } })
                    .disabled(preview || download.running || pending != nil)
                    .help("Enter the device folder path. A dot means the current folder.")
                if !trail.path.isEmpty {
                    Button("Cancel") { draft = trail.path; editPath = false; message = "" }
                        .buttonStyle(TCPAction(.simple, compact: true)).disabled(pending != nil || download.running)
                }
            }
            if preview {
                Label("Offline preview", systemImage: "eye").font(.callout).foregroundStyle(TCPStyle.blue)
            } else {
                Button(current ? "Refresh" : "List folder", systemImage: current ? "arrow.clockwise" : "folder") {
                    visit(draft)
                }.buttonStyle(TCPAction(reader.active && !current ? .primary : .standard))
                    .disabled(!browsing || !tcpRemotePathOK(draft))
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                TCPFileIcon(name: "", folder: true, size: 90)
                Image(systemName: "arrow.down.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, TCPStyle.primary).font(.system(size: 32, weight: .semibold))
                    .background(TCPStyle.panel, in: Circle()).padding(.bottom, 5).offset(x: 6)
            }.accessibilityHidden(true)
            Text(reader.active ? "Choose a device folder" : "Connect to browse files")
                .font(.system(size: 19, weight: .semibold))
            Text(reader.active ? "When the shell is ready, click List folder to browse the current directory or enter another path." :
                     "Check the address and port above, then click Connect.\nYou can copy files or entire folders to your Mac.")
                .font(.system(size: 13)).foregroundStyle(TCPStyle.subtle).lineSpacing(3)
                .multilineTextAlignment(.center).frame(maxWidth: 425)
            if !reader.active {
                Button("Explore sample folder", systemImage: "eye") {
                    preview = true; visit(TCPExample.root)
                }.buttonStyle(TCPAction()).padding(.top, 4)
                    .help("Try both file views offline. No device access or downloads.")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    @ViewBuilder private var browser: some View {
        if let pending {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading \(pending.path)…").lineLimit(2).truncationMode(.middle)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if trail.path.isEmpty {
            welcome
        } else if items.isEmpty {
            TCPPlaceholder(symbol: "folder", title: "No files to display", detail: "Only regular files and folders appear here. Check Terminal for other entries.")
        } else if rows.isEmpty {
            VStack(spacing: 6) {
                TCPPlaceholder(symbol: "magnifyingglass", title: "No matches", detail: "Try another name or clear your search.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear search") { filter = "" }.buttonStyle(TCPAction())
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TCPFileCollection(items: rows, layout: layout, preview: preview, selected: $selected, ascending: $ascending,
                open: { name in if browsing && current { visit(trail.child(name)) } },
                download: { name in chooseDestination([name]) })
                .id(trail.path).disabled(!browsing || !current)
        }
    }
    private var selectionBar: some View {
        HStack(spacing: 10) {
            if preview {
                Text("Sample only · \(countLabel)").foregroundStyle(TCPStyle.blue)
            } else if !trail.path.isEmpty {
                Text(countLabel).foregroundStyle(TCPStyle.subtle).monospacedDigit()
            } else {
                Label("Device to Mac", systemImage: "arrow.down.to.line").foregroundStyle(TCPStyle.subtle)
            }
            if !selected.isEmpty {
                Button("Clear") { selected.removeAll() }.buttonStyle(TCPAction(.simple, compact: true))
            }
            Spacer(minLength: 4)
            if preview { Text("Downloads are off").font(.caption).foregroundStyle(TCPStyle.subtle) }
            Button(selected.isEmpty ? "Download selected…" : "Download \(selected.count) " + (selected.count == 1 ? "item…" : "items…"),
                   systemImage: "arrow.down.to.line") { chooseDestination(selected) }
                .buttonStyle(TCPAction(.primary))
                .disabled(selected.isEmpty || !allowDownload)
        }
    }
    private var transferBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if download.ready {
                    Text("Receiver ready").font(.headline)
                    Button(showCommand ? "Hide command" : "Show command") { showCommand.toggle() }
                        .buttonStyle(TCPAction(.simple, compact: true))
                    Spacer()
                    Button("Copy command", systemImage: "doc.on.doc") { download.copyCommand() }
                        .buttonStyle(TCPAction())
                    Button("Send command", systemImage: "paperplane.fill") { download.send(reader: reader) }
                        .buttonStyle(TCPAction(.primary)).disabled(!reader.active)
                } else {
                    Text(download.phase).font(.headline)
                    ProgressView().progressViewStyle(.linear)
                    Text("\(download.bytes.formatted()) bytes").monospacedDigit()
                }
                Button("Stop") { download.cancel() }.buttonStyle(TCPAction(.stop))
            }
            if showCommand && download.ready {
                ScrollView(.horizontal) {
                    Text(verbatim: download.command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(height: 26)
            }
            Text(download.bytes == 0 ? download.status : "Compressed bytes received · total unknown · 64 GiB extracted limit")
                .font(.callout).foregroundStyle(TCPStyle.subtle)
        }
    }
    @ViewBuilder private var info: some View {
        if !message.isEmpty {
            Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                .lineLimit(2).textSelection(.enabled).help(message)
        } else if !current && !trail.path.isEmpty && pending == nil {
            Text("Path changed. Click List folder to update the view.").foregroundStyle(TCPStyle.blue)
        } else if showTransfer && !download.running {
            Text(download.status).lineLimit(2).truncationMode(.middle).help(download.status)
                .textSelection(.enabled).foregroundStyle(TCPStyle.subtle)
        } else if !trail.path.isEmpty && !download.running {
            Text(preview ? "Example files only. Double-click a folder or use Open to look inside." :
                 "Double-click a folder to open it. Download copies the item without changing the original.")
                .foregroundStyle(TCPStyle.subtle)
        }
    }
    var body: some View {
        Group {
            if visible {
                VStack(alignment: .leading, spacing: 13) {
                    heading
                    location
                    browser.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 11))
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(TCPStyle.line))
                    info.font(.callout)
                    if download.running { transferBar } else { selectionBar }
                }
            } else { Color.clear.frame(width: 0, height: 0) }
        }
        .onChange(of: reader.reply) { _, text in readListing(text) }
        .onChange(of: reader.active) { _, active in
            let preparedPath = active && !preview && trail.path.isEmpty ? draft : "."
            reset()
            if !active && download.status.hasPrefix("Download request write failed") { showTransfer = true }
            draft = preparedPath
        }
        .onChange(of: address) { _, _ in if message.hasPrefix("Check the address under This Mac") { message = "" } }
    }
}
