import SwiftUI
import Darwin
let accent=Color(red:0.32,green:0.95,blue:0.83)
func patched(_ d:Data,_ at:Int,_ replacement:[UInt8],_ dest:URL)throws {
 guard at>=0,at<=d.count-replacement.count else{throw CocoaError(.fileReadTooLarge)}
 var copy=d;copy.replaceSubrange(at..<at+replacement.count,with:replacement)
 try copy.write(to:dest,options:.withoutOverwriting)
}
func connection(_ host:String,_ user:String,_ port:String,_ nc:Bool)->String? {
 let h=clean(host),u=clean(user)
 var ip=in6_addr()
 let dns=h.utf8.count<=253 && h.split(separator:".",omittingEmptySubsequences:false).allSatisfy{label in
 !label.isEmpty && label.count<=63 && label.first != "-" && label.last != "-" && label.allSatisfy{$0.isASCII && ($0.isLetter || $0.isNumber || $0=="-")}
 }
 guard dns || inet_pton(AF_INET6,h,&ip)==1,!u.isEmpty,u.count<=64,u.first != "-",u.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0))}),let p=UInt16(clean(port)),p>0 else{return nil}
 let proxy=nc ? " -o 'ProxyCommand=/usr/bin/nc %h %p'":""
 return "/usr/bin/ssh -F /dev/null -o StrictHostKeyChecking=ask -o ConnectTimeout=15"+proxy+" -p \(p) -l \(u) \(h)"
}
func rawCommand(_ host:String,_ port:String)->String? {
 guard connection(host,"placeholder",port,false) != nil,let n=UInt16(clean(port)) else{return nil}
 return "/usr/bin/nc "+clean(host)+" "+String(n)
}
func script(_ cmd:String)->String {"tell application \"Terminal\"\nactivate\ndo script \""+cmd+"\"\nend tell"}
struct Converter:View {
 @State var url:URL?
 @State var data=Data()
 @State var offset="0"
 @State var bytes="E8 03"
 @State var little=true
 @State var width=2
 @State var kind=Kind.unsigned
 @State var value=""
 @State var notice=""
 var n:Int {kind == .float ? 4:kind == .double ? 8:width}
 var pos:Int? {let s=clean(offset).lowercased();return s.hasPrefix("0x") ? Int(s.dropFirst(2),radix:16):Int(s)}
 var current:[UInt8]? {
 if url==nil {guard let b=parse(bytes),b.count==n else{return nil};return b}
 guard let i=pos,i>=0,i<=data.count-n else{return nil};return Array(data[i..<i+n])
 }
 func open(){
 let p=NSOpenPanel()
 guard p.runModal() == .OK,let u=p.url else{return}
 do {
 let r=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
 guard r.isRegularFile==true,(r.fileSize ?? Int.max)<=134217728 else{notice="Choose a regular file up to 128 MiB.";return}
 data=try Data(contentsOf:u);url=u;value="";offset="0";notice=""
 }catch{notice=error.localizedDescription}
 }
 func save(_ a:[UInt8]){
 guard let u=url,let i=pos,current != nil else{return}
 let p=NSSavePanel();p.nameFieldStringValue=u.deletingPathExtension().lastPathComponent+" edited."+(u.pathExtension.isEmpty ? "bin":u.pathExtension)
 p.message="Use a new name. The original is protected."
 if p.runModal() == .OK,let d=p.url {
 do{try patched(data,i,a,d);notice="Saved copy: "+d.path+" • Original still open."}catch{notice="Could not save. Choose an unused name. "+error.localizedDescription}
 }
 }
 var body:some View {
 VStack(alignment:.leading,spacing:15){
 DisclosureGroup("How do I choose the position and format?"){
 Text("Position counts bytes from zero. Use an offset from the file format or a comparison. Example: row 0x10, third byte = 0x12 (18). UInt16 means 2 bytes, UInt32 means 4. Signed allows negatives. E8 03 is 1000 little endian but 59395 big endian. Confirm using a known value before editing.").font(.callout)
 }
 HStack{Text(url?.lastPathComponent ?? "Try the example or paste your bytes").bold().lineLimit(1);Spacer()
 if url != nil {Button("Calculator"){url=nil;data=Data();value="";notice=""}}
 Button("Open File…"){open()}.keyboardShortcut("o")}
 if url==nil {TextField("Hex bytes, e.g. E8 03",text:$bytes).monospaced()}
 else {HStack{Text("File position");TextField("0 or 0x00",text:$offset).frame(width:140);Text("Count from 0  •  \(data.count) bytes total").foregroundStyle(.secondary)}}
 HStack{
 Picker("Read as",selection:$kind){ForEach(Kind.allCases,id:\.self){k in Text(k.rawValue).tag(k)}}
 if kind != .float && kind != .double {Picker("Bytes",selection:$width){ForEach(1...8,id:\.self){Text(String($0)).tag($0)}}.frame(width:125)}
 }
 if kind != .raw && kind != .ascii && n>1 {
 Picker("Byte order",selection:$little){Text("Little endian • low byte first").tag(true);Text("Big endian • high byte first").tag(false)}.pickerStyle(.segmented)
 }
 let old=current
 let next=kind.encode(value,n,little)
 VStack(alignment:.leading,spacing:10){
 Text("CURRENT VALUE").font(.caption.bold()).foregroundStyle(.secondary)
 if let b=old {
 Text(kind.decode(b,little)).font(.system(size:26,weight:.semibold,design:.monospaced)).textSelection(.enabled)
 Text(hex(b)+"   •   "+b.map{String(repeating:"0",count:8-String($0,radix:2).count)+String($0,radix:2)}.joined(separator:" ")).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
 } else {Text(url==nil ? "Enter exactly \(n) bytes, or adjust the byte count.":"That range is outside the file.").foregroundStyle(.orange)}
 Divider()
 TextField("Enter the new value",text:$value)
 if let a=next {
 Text("New bytes   "+hex(a)).font(.title3.monospaced()).foregroundStyle(accent).textSelection(.enabled)
 Text("Stored value: "+kind.decode(a,little)).textSelection(.enabled)
 HStack{
 Button("Copy Hex"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(hex(a),forType:.string)}
 Spacer()
 if url != nil {Button("Save Edited Copy…"){save(a)}.disabled(old==nil || old==a).buttonStyle(.borderedProminent)}
 }
 } else {Text(value.isEmpty ? "Your converted bytes will appear here.": "That value doesn’t fit this format (\(n) bytes).").foregroundStyle(value.isEmpty ? Color.secondary:.orange)}
 }.padding(18).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.065),in:RoundedRectangle(cornerRadius:16))
 Text("The same bytes can mean different things. Use the file’s documented format and position. Editing may invalidate checksums or signatures.").font(.callout).foregroundStyle(.secondary)
 Text(notice).foregroundStyle(accent).textSelection(.enabled)
 Spacer()
 }.onChange(of:kind){_,_ in value=""}
 }
}
struct LinkForm:View {
 @AppStorage("plainMode") var plain=true
 @AppStorage("plainHost") var address=""
 @AppStorage("plainPort") var number="2222"
 @AppStorage("address") var host=""
 @AppStorage("login") var user=""
 @AppStorage("port") var port="22"
 @AppStorage("netcat") var nc=true
 @State var notice=""
 var body:some View {
 VStack(alignment:.leading,spacing:18){
 HStack{Text("Connect to your device").font(.title2.bold());Spacer()
 Button("Start SSH Demo",systemImage:"play.circle.fill"){
 guard let url=Bundle.main.url(forResource:"Start SSH Demo",withExtension:"command",subdirectory:"Demo") else{notice="Demo unavailable.";return}
 NSWorkspace.shared.open([url],withApplicationAt:URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app"),configuration:NSWorkspace.OpenConfiguration()){_,err in
 DispatchQueue.main.async {notice=err?.localizedDescription ?? "Local demo opened in Terminal. Try help or exit."}
 }
 }.buttonStyle(.borderedProminent)}
 Picker("",selection:$plain){Text("Netcat • TCP").tag(true);Text("SSH • Secure Shell").tag(false)}.pickerStyle(.segmented).labelsHidden().onChange(of:plain){_,_ in notice=""}
 Text("Device address").bold()
 TextField("device.local or IP address",text:plain ? $address:$host)
 HStack{if !plain {TextField("SSH username",text:$user)};Text("Port");TextField("Port",text:plain ? $number:$port).frame(width:90)}
 if !plain {Toggle("Route SSH through Netcat",isOn:$nc).toggleStyle(.switch)}
 Text(plain ? "Direct TCP, just like nc in Terminal. No SSH username is sent." : "Use the account name on the remote device, not necessarily your Mac login.").foregroundStyle(.secondary)
 let cmd=plain ? rawCommand(address,number):connection(host,user,port,nc)
 VStack(alignment:.leading,spacing:12){
 Text("TERMINAL PREVIEW").font(.caption.bold()).foregroundStyle(accent)
 Text(cmd ?? (plain ? "Check address and port (1–65535)." : "Enter a valid host, username and port.")).font(.system(size:13,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
 }.padding(18).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.065),in:RoundedRectangle(cornerRadius:16))
 HStack{
 Button("Copy Command"){if let c=cmd {NSPasteboard.general.clearContents();NSPasteboard.general.setString(c,forType:.string)}}
 Spacer()
 Button("Connect in Terminal"){if let c=cmd {
 var err:NSDictionary?
 _=NSAppleScript(source:script(c))?.executeAndReturnError(&err)
 notice=err==nil ? "Check Terminal for the connection result.":"Terminal didn’t open. Use Copy Command and paste it into Terminal."
 }}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
 }.disabled(cmd==nil)
 Text(plain ? "Netcat does not encrypt traffic. The device may show its own prompt. Press Control-C to disconnect." : "Check the device fingerprint before accepting. Enter passwords only in Terminal.").font(.callout).foregroundStyle(.secondary)
 Text(notice).foregroundStyle(accent)
 Spacer()
 }
 }
}
let library=["ls":"Lists files and folders.","ls -lah":"Shows hidden entries, sizes and permissions.","pwd":"Shows the current folder.","whoami":"Shows your account name.","status":"Asks this demo device for its status. Not a standard shell command.","echo":"Prints text. The demo displays it literally.","date":"Shows the current date and time.","help":"Lists the practice commands."]
func explainLine(_ s:String)->String {
 let t=clean(s)
 if t.hasPrefix("#!"){return "Names the interpreter for the script."}
 if t.hasPrefix("#"){return "A comment, not a command."}
 if t.isEmpty{return "Blank line."}
 return library[t] ?? (t.hasPrefix("echo ") ? library["echo"]!:"Not recognised. Review in SH editor. This line will be skipped.")
}
func simulate(_ s:String)->String {
 let t=clean(s)
 if t.hasPrefix("echo "){return String(t.dropFirst(5))}
 switch t {
 case "pwd":return "/home/demo"
 case "whoami":return "demo"
 case "ls","ls -lah":return "welcome.txt    sample.sh    practice.bin"
 case "status":return "Practice device online • simulated"
 case "date":return Date().formatted()
 case "help":return library.keys.sorted().joined(separator:"   ")
 default:return t.hasPrefix("#") || t.isEmpty ? "":"Skipped: "+t
 }
}
func folderRequest(_ path:String)->String? {
 guard path.count<512,path.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || "/._- ".contains($0))}),!path.hasPrefix("-") else{return nil}
 return "ls -la \""+(path.isEmpty ? ".":path)+"\"\n"
}
struct FilesPane:View {
 @AppStorage("address") var host=""
 @AppStorage("login") var login=""
 @AppStorage("port") var port="22"
 @State var folder="."
 @State var listing=""
 @State var busy=false
 func fetch(){
 guard let line=folderRequest(folder),connection(host,login,port,false) != nil else{return}
 let dest=clean(login)+"@"+(host.contains(":") ? "["+clean(host)+"]":clean(host))
 let args=["-F","/dev/null","-oStrictHostKeyChecking=yes","-oBatchMode=yes","-oConnectTimeout=10","-P",clean(port),"-b","-",dest]
 busy=true;listing=""
 DispatchQueue.global().async {
 let p=Process(),input=Pipe(),output=Pipe()
 p.executableURL=URL(fileURLWithPath:"/usr/bin/sftp");p.arguments=args;p.standardInput=input;p.standardOutput=output;p.standardError=output
 do{
 try p.run();try input.fileHandleForWriting.write(contentsOf:Data(line.utf8));try input.fileHandleForWriting.close()
 let data=output.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
 let text=String(decoding:data.prefix(150000),as:UTF8.self)+(data.count>150000 ? "\nPreview truncated.":"")
 DispatchQueue.main.async {listing=dest+"\n"+text;busy=false}
 }catch{DispatchQueue.main.async {listing=error.localizedDescription;busy=false}}
 }
 }
 var body:some View {
 VStack(alignment:.leading,spacing:16){
 Text("Read-only SFTP listing").font(.title2.bold())
 Text("Use Connect → SSH to enter an account and host. Requires a trusted host key, existing key-based access and SFTP support. Plain Netcat cannot list files by itself.")
 Text("SSH destination: "+login+"@"+host+" : "+port).foregroundStyle(accent)
 HStack{TextField("Folder path",text:$folder);Button(busy ? "Reading…":"List folder"){fetch()}.disabled(busy || folderRequest(folder)==nil || connection(host,login,port,false)==nil)}
 Text("Use . for your starting folder. Enter a folder path to view another directory.")
 ScrollView{Text(listing).monospaced().textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
 }
 }
}
struct Dashboard:View {
 @ObservedObject var m:Model
 @StateObject var reader=Reader()
 @State var page="TCP Browser"
 @State var command=""
 @State var history=[String]()
 @State var code="#!/bin/sh\nwhoami\npwd\nls\necho Hello"
 @State var title="sample.sh"
 @State var files=[URL]()
 @State var message=""
 @AppStorage("savedProfiles") var saved=""
 @AppStorage("plainMode") var plain=true
 @AppStorage("plainHost") var address=""
 @AppStorage("plainPort") var number="2222"
 @AppStorage("address") var host=""
 @AppStorage("login") var login=""
 @AppStorage("port") var port="22"
 var profile:String {plain ? "TCP|"+address+"|"+number+"|–":"SSH|"+host+"|"+port+"|"+login}
 func record(_ s:String){history=Array((history+[s]).suffix(100))}
 func open(_ u:URL){
 m.load([u])
 }
 func load(_ u:URL){
 do{guard (try u.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=65536 else{message="Preview limit: 64 KiB.";return}
 code=try String(contentsOf:u,encoding:.utf8);title=u.lastPathComponent;message="";record("Opened "+title)
 }catch{message=error.localizedDescription}
 }
 var body:some View {
 // The browser owns its scrolling regions. Keep the connection and controls pinned.
 if page == "TCP Browser" && m.plan == nil && m.demoMessage.isEmpty {
    pageContent.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
 } else {
    ScrollView { pageContent.frame(minHeight:660) }
 }
 }
 private var pageContent:some View {
 VStack(alignment:.leading,spacing:14){
 if let plan=m.plan {PlanCard(m:m,plan:plan)}
 if !m.demoMessage.isEmpty {
 VStack(alignment:.leading,spacing:9){
 Text("Local demo • no network connection").bold().foregroundStyle(accent)
 ScrollView{Text(m.demoMessage).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(height:78)
 HStack{Button("Save demo .bin…"){if let d=m.demo{m.save(Array(d),"demo settings.bin")}}.disabled(m.demo==nil || m.applying)
 Button("Undo demo change"){m.demo=m.previousDemo;m.previousDemo=nil;m.demoMessage="Restored previous demo state."}.disabled(m.demo==nil || m.applying)}
 }.padding().background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
 }
 Picker("",selection:$page){ForEach(["Connect","TCP Browser","Devices","Files","Console","Scripts","Commands","History"],id:\.self){Text($0).tag($0)}}.labelsHidden().pickerStyle(.segmented)
 switch page {
 case "Connect":LinkForm()
 case "TCP Browser":LivePane(reader:reader).frame(minHeight:530)
 case "Devices":
 Text("Saved destinations").font(.title2.bold())
 Text("Choose a mode on Connect, then save its address here. No passwords are stored.")
 Button("Save "+profile.replacingOccurrences(of:"|",with:"  ")){
 if !saved.components(separatedBy:"\n").contains(profile){saved+=profile+"\n"}
 }.disabled(plain ? rawCommand(address,number)==nil:connection(host,login,port,false)==nil)
 ScrollView{VStack(alignment:.leading){ForEach(saved.split(separator:"\n").map(String.init),id:\.self){p in
 HStack{Button(p.replacingOccurrences(of:"|",with:"   ")){let a=p.components(separatedBy:"|");guard a.count==4 else{return};plain=a[0]=="TCP";if plain{address=a[1];number=a[2]}else{host=a[1];port=a[2];login=a[3]};page="Connect"};Button("Remove"){saved=saved.replacingOccurrences(of:p+"\n",with:"")}}
 }}}
 case "Files":BrowserPane()
 case "Console":
 Text("Practice console • simulated device").font(.title2.bold()).foregroundStyle(accent)
 Text("No device connection. Try a button or type help. Real SSH and TCP sessions stay in Terminal.")
 HStack{ForEach(["help","ls","pwd","whoami","status"],id:\.self){s in Button(s){command=s;record("> "+s+"\n"+simulate(s))}}}
 HStack{TextField("Practice command",text:$command).onSubmit{record("> "+command+"\n"+simulate(command))};Button("Try"){record("> "+command+"\n"+simulate(command))}}
 Text(explainLine(command)).foregroundStyle(accent)
 log
 case "Scripts":
 HStack{Button("Add local files…"){
 let p=NSOpenPanel();p.allowsMultipleSelection=true
 if p.runModal() == .OK {for u in p.urls where ["sh","bin"].contains(u.pathExtension.lowercased()) && !files.contains(u){files.append(u)};if let u=p.urls.first,u.pathExtension.lowercased()=="sh"{load(u)}}
 };Button("Simulate script"){record(title+" • simulation\n"+code.components(separatedBy:"\n").map(simulate).joined(separator:"\n"));page="History"}}
 Text("Session library • Open .sh files in SH editor for syntax checks. Simulation only recognises practice commands. Nothing is executed.")
 Text(message).foregroundStyle(.orange)
 ScrollView{VStack(alignment:.leading,spacing:10){
 ForEach(files,id:\.self){u in HStack{Text(u.lastPathComponent);Spacer();if u.pathExtension.lowercased()=="sh"{Button("Preview"){load(u)}};Button("Open in editor"){open(u)}}}
 Text(title).font(.title2.bold())
 let lines=code.components(separatedBy:"\n")
 ForEach(lines.indices,id:\.self){i in Text(lines[i]).monospaced().textSelection(.enabled);Text(explainLine(lines[i])).foregroundStyle(accent)}
 }.frame(maxWidth:.infinity,alignment:.leading)}
 case "Commands":
 ScrollView{VStack(alignment:.leading,spacing:13){ForEach(library.keys.sorted(),id:\.self){key in Text(key).monospaced().foregroundStyle(accent);Text(library[key] ?? "")}}.frame(maxWidth:.infinity,alignment:.leading)}
 default:Button("Clear session history"){history=[]};log
 }
 Spacer(minLength:0)
 }
 }
 var log:some View {ScrollView{Text(history.reversed().joined(separator:"\n\n")).monospaced().textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}}
}
