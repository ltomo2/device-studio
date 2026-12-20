import SwiftUI
import AppKit

// One-file, time-limited HTTP sender. Data is exposed only at a random URL.
final class TCPUpload: ObservableObject {
 @Published var address = ""
 @Published private(set) var displayName = ""
 @Published var progress: Double = 0
 @Published var status = "Choose the Mac address reachable by the device."
 @Published var running = false
 @Published var lifetime = 5
 @Published var ready = false
 @Published var url = ""
 private var snapshotDirectory: URL?
 private var pendingCommand = ""
 private var process: Process?
 private let script = #"""
import sys, http.server, socketserver, time, os, threading
address, path, token, seconds = sys.argv[1:]
size = os.path.getsize(path)
class Handler(http.server.BaseHTTPRequestHandler):
 def log_message(self,*args): pass
 def do_GET(self):
  if self.path != '/' + token:
   self.send_error(404); return
  try:
   self.connection.settimeout(10)
   with open(path,'rb') as f:
    self.send_response(200); self.send_header('Content-Length',str(size)); self.end_headers()
    sent=0
    while True:
     chunk=f.read(65536)
     if not chunk: break
     self.wfile.write(chunk); self.wfile.flush(); sent+=len(chunk)
     print('PROGRESS %d %d' % (sent,size),flush=True)
   print('SENT',flush=True)
  except Exception as e: print('ERROR '+str(e),flush=True)
  self.server.finished=True
class Server(http.server.HTTPServer):
 allow_reuse_address=True
 def get_request(self):
  sock, address = super().get_request(); sock.settimeout(10); return sock, address
s=Server((address,0),Handler); s.timeout=1; s.finished=False
print('READY '+str(s.server_port),flush=True)
def expire():
 print('TIMEOUT',flush=True); os._exit(0)
watchdog=threading.Timer(int(seconds),expire); watchdog.daemon=True; watchdog.start()
while not s.finished: s.handle_request()
watchdog.cancel(); s.server_close()
"""#
 func cancel(){let p=process;process=nil;if p?.isRunning == true {p?.terminate()};if let d=snapshotDirectory {try? FileManager.default.removeItem(at:d)};snapshotDirectory=nil;running=false;ready=false;url="";pendingCommand="";status="Upload server stopped. A partial device file may remain."}
 private func ipv4(_ s:String)->Bool {
  let p=s.split(separator:".",omittingEmptySubsequences:false)
  guard p.count==4,p.allSatisfy({!$0.isEmpty && $0.allSatisfy(\.isNumber) && Int($0) != nil && Int($0)! <= 255}) else{return false}
  return s != "0.0.0.0" && !s.hasPrefix("127.")
 }
 deinit {if process?.isRunning == true {process?.terminate()};if let d=snapshotDirectory {try? FileManager.default.removeItem(at:d)}}
 func choose(){
  let ip=address.trimmingCharacters(in:.whitespacesAndNewlines)
  guard ipv4(ip) else {status="Enter this Mac’s reachable IPv4 address (not 0.0.0.0 or loopback).";return}
  let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false;panel.message="Choose a .sh file to download to /tmp and run with bash on the device."
  guard panel.runModal() == .OK,let file=panel.url else{return}
  let name=file.lastPathComponent
  guard file.pathExtension.lowercased()=="sh",name.utf8.count <= 120,!name.hasPrefix("-"),name.unicodeScalars.allSatisfy({$0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0))}) else {status="Use a .sh filename containing only ASCII letters, digits, dot, underscore or hyphen.";return}
  let kind=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]);guard kind?.isRegularFile == true,kind?.isSymbolicLink != true else {status="Choose a regular file, not a symbolic link.";return}
  let alert=NSAlert();alert.messageText="Start a server for \(name)?";alert.informativeText="This Mac (\(ip)) will share only this file for up to \(lifetime) min over unencrypted HTTP. Choose Download and run when the shell is idle: it downloads to /tmp, makes the file executable, then runs it with /bin/bash. An interrupted copy may leave a partial file. Existing files are protected only on shells that support noclobber.";alert.addButton(withTitle:"Start server");alert.addButton(withTitle:"Cancel");guard alert.runModal() == .alertFirstButtonReturn else{return}
  if let problem = TCPInterface.problem(ip) {status = "Server couldn’t start: " + problem;return}
  let dir=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("ds-upload-"+UUID().uuidString,isDirectory:true)
  let snapshot=dir.appendingPathComponent(name)
  do {let size=(try file.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? 0;guard size <= 134217728 else {status="Choose a file no larger than 128 MiB.";return};try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]);try FileManager.default.copyItem(at:file,to:snapshot)} catch {try? FileManager.default.removeItem(at:dir);status="Could not prepare file: \(error.localizedDescription)";return}
  snapshotDirectory=dir
  let token=UUID().uuidString.replacingOccurrences(of:"-",with:"")+UUID().uuidString.replacingOccurrences(of:"-",with:"")
  let p=Process(),out=Pipe();p.executableURL=URL(fileURLWithPath:"/usr/bin/python3");p.arguments=["-u","-c",script,ip,snapshot.path,token,String(lifetime*60)];p.standardOutput=out;p.standardError=out
  do {try p.run()}catch{try? FileManager.default.removeItem(at:dir);snapshotDirectory=nil;status="Unable to start Python HTTP server: \(error.localizedDescription)";return}
  displayName=name
  process=p;running=true;ready=false;pendingCommand="";progress=0;status="Starting temporary single-file server…"
  DispatchQueue.global(qos:.userInitiated).async { [weak self] in
   var buffer=""
   while true {
    let data=out.fileHandleForReading.availableData
    if data.isEmpty {break}
    buffer += String(decoding:data,as:UTF8.self)
    while let index=buffer.firstIndex(of:"\n") {
     let line=String(buffer[..<index]);buffer.removeSubrange(...index)
     DispatchQueue.main.async { [weak self] in
      guard let self=self,self.process === p else{return}
      if line.hasPrefix("READY "),let port=Int(line.dropFirst(6)) {
       let url="http://\(ip):\(port)/\(token)"
       let cmd="( set -C; curl --fail --silent --show-error '\(url)' > '/tmp/\(name)' ) && chmod +x -- '/tmp/\(name)' && /bin/bash '/tmp/\(name)'"
       self.pendingCommand=cmd;self.url=url;self.ready=true;self.status="Server ready for \(self.lifetime) minutes. Download and run when the shell is ready."
      } else if line.hasPrefix("PROGRESS ") {
       let v=line.split(separator:" ");if v.count==3,let n=Double(v[1]),let d=Double(v[2]),d>0{self.progress=min(n/d,1)}
      } else if line=="SENT" {self.progress=1;self.status="All bytes served. Check the device shell for curl success; this does not prove the file was saved."}
      else if line=="TIMEOUT" {self.status="No completed fetch before timeout. Check address and device access."}
      else if !self.ready && TCPInterface.addressLost(line) {self.status="Server couldn’t start: "+TCPInterface.bindMessage(ip)}
      else if line.hasPrefix("ERROR ") {self.status="Transfer failed: "+String(line.dropFirst(6))}
     }
    }
   }
   p.waitUntilExit()
   DispatchQueue.main.async { [weak self] in if let self=self,self.process === p {self.process=nil;self.running=false;self.ready=false;self.url="";self.pendingCommand="";if let d=self.snapshotDirectory {try? FileManager.default.removeItem(at:d)};self.snapshotDirectory=nil;if p.terminationStatus != 0 && !self.status.hasPrefix("Server couldn’t start:") {self.status="Upload server exited with code \(p.terminationStatus). Check Python and the Mac address."}} }
  }
 }
}
extension TCPUpload {
 func sendRequest(reader: Reader) {
  guard ready, reader.active, !pendingCommand.isEmpty else {return}
  guard reader.send(pendingCommand) else {status="Download-and-run request wasn’t written. Check the TCP session, then try again.";return}
  pendingCommand="";ready=false;status="Download-and-run request sent. Check Terminal for the script output and exit status."
 }
}
struct TCPUploadView: View {
    @ObservedObject var reader: Reader
    @ObservedObject var upload: TCPUpload
    let address: String
    let checkedIP: () -> String?
    @State private var showLink = false
    @State private var needsAddress = false

    private func prepare() {
        guard let ip = checkedIP() else { needsAddress = true; return }
        needsAddress = false; showLink = false
        upload.address = ip
        upload.choose()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Upload a script").font(.system(size: 21, weight: .semibold))
                Spacer()
                Label("Device: /tmp", systemImage: "folder").font(.callout).foregroundStyle(TCPStyle.subtle)
            }
            VStack(spacing: 15) {
                ZStack(alignment: .bottomTrailing) {
                    TCPFileIcon(name: "script.sh", folder: false, size: 82)
                    Image(systemName: "arrow.up.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, TCPStyle.primary).font(.system(size: 30, weight: .semibold))
                        .background(TCPStyle.panel, in: Circle()).offset(x: 4)
                }.accessibilityHidden(true)
                if upload.running {
                    Text(verbatim: upload.displayName).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                    HStack {
                        Text("Bytes served").foregroundStyle(TCPStyle.subtle)
                        Spacer()
                        Text(upload.progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }.frame(maxWidth: 410)
                    ProgressView(value: upload.progress).progressViewStyle(.linear)
                        .accessibilityLabel("Bytes served by this Mac").frame(maxWidth: 410)
                    Text(upload.status).multilineTextAlignment(.center).lineSpacing(2)
                        .foregroundStyle(TCPStyle.subtle).frame(maxWidth: 490).textSelection(.enabled)
                    if !upload.url.isEmpty {
                        Button(showLink ? "Hide temporary link" : "Show temporary link", systemImage: "link") {
                            showLink.toggle()
                        }.buttonStyle(TCPAction(.simple, compact: true))
                        if showLink {
                            Text(verbatim: upload.url).font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: 510).lineLimit(3)
                        }
                    }
                    HStack {
                        Button("Stop server") { upload.cancel() }.buttonStyle(TCPAction(.stop))
                        if upload.ready {
                            Button("Download and run", systemImage: "play.fill") {
                                upload.sendRequest(reader: reader)
                            }.buttonStyle(TCPAction(.primary)).disabled(!reader.active)
                        }
                    }
                } else {
                    Text("Download and run a .sh file on your device").font(.system(size: 18, weight: .semibold))
                    Text("Choose a file to start a temporary server on this Mac.\nDownload and run sends one command that saves it under /tmp, marks it executable, then runs it with bash.")
                        .foregroundStyle(TCPStyle.subtle).multilineTextAlignment(.center).lineSpacing(3)
                    VStack(alignment: .center, spacing: 8) {
                        Text("Server lifetime").font(.callout.weight(.semibold))
                        Picker("Server lifetime", selection: $upload.lifetime) {
                            Text("1 min").tag(1); Text("5 min").tag(5); Text("15 min").tag(15)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 242)
                    }.padding(.vertical, 4)
                    Button("Choose .sh file…", systemImage: "folder", action: prepare)
                        .buttonStyle(TCPAction(.primary))
                    if needsAddress {
                        Text("Check the address under This Mac, then choose your file.").foregroundStyle(.orange)
                    } else if !upload.status.hasPrefix("Choose the Mac address") {
                        Text(upload.status).multilineTextAlignment(.center).frame(maxWidth: 490)
                            .foregroundStyle(TCPStyle.subtle).textSelection(.enabled)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(TCPStyle.line))
            Label(upload.running && !reader.active ? "Connect to the TCP shell to send a request." :
                   "One file, up to 128 MiB. Check Terminal for the script’s output and exit status.",
                   systemImage: "info.circle").font(.callout).foregroundStyle(TCPStyle.subtle)
        }
        .onChange(of: address) { _, _ in needsAddress = false }
    }
}
