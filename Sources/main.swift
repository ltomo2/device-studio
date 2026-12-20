import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

let lut=(0...255).map{String(format:"%02X",$0)}
func addr(_ n:Int)->String { String(format:"%08X",n) }
let crcTable=(0..<256).map{ i -> UInt32 in
 var v=UInt32(i)
 for _ in 0..<8 {v=v&1==1 ? (v>>1)^0xedb88320 : v>>1}
 return v
}
struct FileInfo {
 private(set) var elf:ELFInfo? = nil
 private(set) var firmware:Firmware? = nil
 let url:URL, bytes:[UInt8], hashes:[String], format:String, strings:[String], entropy:Double, zero:Int
 init(_ u:URL,_ b:[UInt8]){
 url=u;bytes=b
 let signatures:[([UInt8],String)]=[([137,80,78,71,13,10,26,10],"PNG image"),([255,216,255],"JPEG image"),([80,75,3,4],"ZIP container"),([31,139],"Gzip"),([127,69,76,70],"ELF"),([207,250,237,254],"Mach-O"),([77,90],"MZ executable header"),([37,80,68,70],"PDF"),([71,73,70,56],"GIF"),([83,81,76,105,116,101,32,102],"SQLite header"),([82,73,70,70],"RIFF container"),([98,112,108,105,115,116],"Binary plist")]
 format=b.isEmpty ? "Empty file":signatures.first{b.starts(with:$0.0)}?.1 ?? "Unknown binary"
 var crc=UInt32.max,counts=[Int](repeating:0,count:256),list=[String](),start=0,total=0
 for (i,x) in b.enumerated(){
 counts[Int(x)]+=1;crc=crcTable[Int((crc ^ UInt32(x))&255)] ^ (crc>>8)
 if x<32 || x>126 {if i-start>=4 && total<1000000 {let t=String(decoding:b[start..<min(i,start+1024)],as:UTF8.self);list.append(addr(start)+"    "+t+(i-start>1024 ? "…":""));total+=t.utf8.count+12};start=i+1}
 }
 if b.count-start>=4 && total<1000000 {list.append(addr(start)+"    "+String(decoding:b[start...].prefix(1024),as:UTF8.self)+(b.count-start>1024 ? "…":""))}
 if total>=1000000 {list.append("Preview limit reached.")}
 strings=list;zero=counts[0]
 entropy=counts.filter{$0>0}.reduce(0.0){s,n in let p=Double(n)/Double(b.count);return s-p*log2(p)}
 let d=Data(b)
 hashes=[SHA256.hash(data:d).map{lut[Int($0)]}.joined(),Insecure.MD5.hash(data:d).map{lut[Int($0)]}.joined(),String(format:"%08X",~crc)]
 elf=ELFInfo(b)
 firmware=Firmware(self)
 }
 static func read(_ u:URL)throws->FileInfo {
 let v=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
 guard v.isRegularFile==true,(v.fileSize ?? Int.max)<=134217728 else {throw NSError(domain:"BIN",code:1,userInfo:[NSLocalizedDescriptionKey:"Choose a regular file up to 128 MB (134,217,728 bytes)."])}
 return FileInfo(u,Array(try Data(contentsOf:u)))
 }
 var report:String {"\(url.path)\n\(bytes.count) bytes • Header suggests: \(firmware?.title ?? format)\nSHA-256  \(hashes[0])\nMD5  \(hashes[1])\nCRC32  \(hashes[2])\n"}
}
func byteSummary(_ a:[UInt8],_ b:[UInt8],_ span:Range<Int>)->String {
 func sample(_ bytes:[UInt8])->String {span.prefix(10).map{$0<bytes.count ? lut[Int(bytes[$0])]:"--"}.joined(separator:" ")}
 return "0x"+addr(span.lowerBound)+"   A  "+sample(a)+"   →   B  "+sample(b)+(span.count>10 ? " …":"")
}
struct Diff {
 var count=0,regions=0,ranges=[Range<Int>](),size=0
 init(_ a:[UInt8],_ b:[UInt8]){
 size=max(a.count,b.count);var start = -1
 for i in 0...size {
 if i<size && (i>=a.count || i>=b.count || a[i] != b[i]) {count+=1;if start<0 {start=i}}
 else if start>=0 {regions+=1;if ranges.count<100000 {ranges.append(start..<i)};start = -1}
 }
 }
 var summary:String {count==0 ? "Identical • every byte matches":"\(count) differing bytes   •   \(regions) regions   •   "+String(format:"%.5f%% match",100*Double(size-count)/Double(size))}
 var report:String {summary+"\nCompared at matching offsets, not aligned after insertions.\n"+(regions>ranges.count ? "First 100,000 regions only.\n":"")+ranges.map{"0x"+addr($0.lowerBound)+" – 0x"+addr($0.upperBound-1)+"   (\($0.count) bytes)"}.joined(separator:"\n")}
}
func patch(_ b:[UInt8],_ pos:Int,_ value:String)->[UInt8]? {
 guard b.indices.contains(pos),value.count==2,let x=UInt8(value,radix:16),value.allSatisfy({$0.isHexDigit}) else {return nil}
 var c=b;c[pos]=x;return c
}
func writeNew(_ bytes:[UInt8],_ url:URL)throws {try Data(bytes).write(to:url,options:.withoutOverwriting)}
if CommandLine.arguments.contains("--flash-test"){
 let file=try FileInfo.read(URL(fileURLWithPath:CommandLine.arguments.last!))
 guard let fw=file.firmware else{fatalError("Missing guide")}
 print(fw.report)
 precondition(fw.tableOK && fw.areas.count==6 && fw.checks.filter{$0.contains("complete image")}.count==2 && fw.report.contains("ESP32 Dashboard"))
 let short=FileInfo(file.url,Array(file.bytes.dropLast(1)))
 precondition(short.firmware!.report.contains("no complete SHA-256"))
 var changed=file.bytes;changed[70000] ^= 1
 precondition(FileInfo(file.url,changed).firmware!.report.contains("integrity check failed"))
 precondition(FileInfo(file.url,[233]).firmware==nil)
 print("PASS original, short, damaged and unknown")
 exit(0)
}
if CommandLine.arguments.contains("--analysis-test"){
 let u=URL(fileURLWithPath:CommandLine.arguments.last!)
 let info=try FileInfo.read(u)
 let scan=try analyse(info,0,Bundle.main.resourceURL!.appendingPathComponent("Scripts"))
 precondition(scan.scan.functions.contains{$0.name.contains("twice")} && scan.code.values.contains{$0.contains("printf")} && scan.asm.values.contains{$0.lowercased().contains("ret")})
 precondition(scan.scan.functions.contains{$0.meaning.contains("display text")} && byteSummary([0],[1],0..<1).contains("00   →   B  01"))
 print("PASS",scan.scan.format,scan.scan.cpu,scan.scan.functions.count,"functions; printf inference, assembly, pseudocode, byte preview")
 exit(0)
}
signal(SIGPIPE,SIG_IGN)
if CommandLine.arguments.contains("--loop-test"){
 let r=Reader();r.start("127.0.0.1",CommandLine.arguments.last!)
 r.send("demo")
 let end=Date().addingTimeInterval(5)
 while r.active && Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
 guard listingRows(r.reply).first?.name=="Test Folder" else{print(r.status,r.text);exit(1)}
 print("PASS TCP input and folder display model");exit(0)
}
if CommandLine.arguments.contains("--elf-test"){try elfTests(URL(fileURLWithPath:CommandLine.arguments.last!));exit(0)}
if CommandLine.arguments.contains("--test"){
 listingTests()
 try binaryTests(URL(fileURLWithPath:CommandLine.arguments.last!))
 try studioTests(URL(fileURLWithPath:CommandLine.arguments.last!))
 try workflowTests(URL(fileURLWithPath:CommandLine.arguments.last!))

 byteTest()
 let dir=URL(fileURLWithPath:CommandLine.arguments.last!),u=dir.appendingPathComponent("original.bin")
 let b=Array("123456789".utf8);try writeNew(b,u)
 let a=try FileInfo.read(u)
 precondition(a.hashes==["15E2B0D3C33891EBB0F1EF609EC419420C20E320CE94C65FBC8C3312448EB225","25F9E794323B453885F5181F1B624D0B","CBF43926"])
 precondition(a.strings.first?.contains("123456789")==true && FileInfo(u,[80,75,3,4]).format=="ZIP container")
 let c=patch(b,2,"FF")!;precondition(patch(b,10,"AB")==nil && patch(b,0,"GG")==nil)
 try writeNew(c,dir.appendingPathComponent("copy.bin"))
 do {try writeNew(c,u);fatalError()}catch{}
 let original=try FileInfo.read(u);precondition(original.bytes==b && c[2]==255)
 let d=Diff(b,c+[1,2]);precondition(d.ranges==[2..<3,9..<11] && d.count==3 && Diff(b,b).count==0 && Diff([],[]).count==0 && Diff(b,[]).count==9)
 try writeNew(Array((a.report+d.report).utf8),dir.appendingPathComponent("report.txt"))
 print("PASS: 3 checksum vectors, ASCII, header, edit validation, copy, overwrite protection, original integrity, comparison, report");exit(0)
}
class Model:ObservableObject {
 @Published var config:FileInfo?
 @Published var draft=[String:String]()
 @Published var plan:ConfigPlan?
 @Published var testing=false
 @Published var preview:Data?
 @Published var analysis:ResultSet?
 @Published var scanning=false
 @Published var scanError=""
 var scanID=UUID()
 let scanner=DispatchQueue(label:"studio.scan",qos:.userInitiated)

 @Published var demo:Data?; @Published var previousDemo:Data?
 @Published var applying=false
 @Published var demoMessage=""
 @Published var tool=0
 @Published var source=""
 @Published var scriptName="Untitled.sh"
 @Published var status=""
 @Published var dirty=false
 func confirm()->Bool {
 if !dirty{return true}
 let alert=NSAlert();alert.messageText="Discard unsaved script edits?";alert.addButton(withTitle:"Keep editing");alert.addButton(withTitle:"Discard")
 return alert.runModal() == .alertSecondButtonReturn
 }
 func review(_ s:String,_ name:String){
 guard confirm() else{return}
 plan=nil;preview=nil;source=s;scriptName=name;tool=2;dirty=false;status=""
 }

 @Published var a:FileInfo?; @Published var b:FileInfo?; @Published var diff:Diff?; @Published var busy=false; @Published var tab=0; @Published var page=0; @Published var index=0; @Published var advanced=false
 func error(_ message:String){let x=NSAlert();x.messageText=message;x.runModal()}
 func load(_ urls:[URL],compare:Bool=false){
 guard !busy,!urls.isEmpty else{return}
 if let u=urls.first,!compare,urls.count==1,["sh","bash","zsh"].contains(u.pathExtension.lowercased()){
 do{guard (try u.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=1048576 else{error("Script limit is 1 MiB.");return}
 review(try String(contentsOf:u,encoding:.utf8),u.lastPathComponent)}catch{self.error(error.localizedDescription)};return
 }
 tool=0
 let prior=compare ? a:nil
 busy=true
 DispatchQueue.global(qos:.userInitiated).async { [self] in
 do {
 let first=try prior ?? FileInfo.read(urls[0])
 let other=prior != nil ? urls[0] : urls.count>1 ? urls[1]:nil
 let second=try other.map{try FileInfo.read($0)}
 let result=second.map{Diff(first.bytes,$0.bytes)}
 DispatchQueue.main.async { [self] in
 if a?.hashes.first != first.hashes.first || a?.url != first.url {config=nil;draft=[:];plan=nil;preview=nil;begin(first)}
 a=first;b=second;diff=result;index=0;page=(result?.ranges.first?.lowerBound ?? 0)/256;tab=second==nil ? (first.elf != nil ? 8:!binaryFields(first).isEmpty ? 7:(settings(first).isEmpty ? 0:6)):3;busy=false
 }
 }catch{DispatchQueue.main.async{self.busy=false;self.error(error.localizedDescription)}}
 }
 }
 func pick(_ compare:Bool=false){
 let p=NSOpenPanel();p.allowsMultipleSelection=a==nil || !compare;p.message=compare && a != nil ? "Choose a second file to compare with the open file.":"Choose one file to inspect or two to compare."
 if p.runModal() == .OK {if p.urls.count>2 {error("Choose at most two files.");return};load(p.urls,compare:compare)}
 }
 func save(_ bytes:[UInt8],_ name:String,open:Bool=false){
 let p=NSSavePanel();p.nameFieldStringValue=name;p.message="Choose a new filename. Existing files are protected."
 if p.runModal() == .OK,let u=p.url {do{try writeNew(bytes,u);if open {load([u])}}catch{self.error("Could not save. Choose an unused name. "+error.localizedDescription)}}
 }
}
if CommandLine.arguments.contains("--auto-test"){
 let model=Model()
 let u=URL(fileURLWithPath:CommandLine.arguments.last!)
 model.load([u])
 let until=Date().addingTimeInterval(120)
 while (model.busy || model.scanning) && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
 guard let a=model.analysis, a.code.values.contains(where:{$0.contains("{")}) else{print("No decompiled code",model.scanError);exit(1)}
 print("PASS automatic open",a.scan.cpu,a.scan.functions.count,"functions",a.code.count,"previews")
 exit(0)
}
let logo=NSImage(contentsOfFile:Bundle.main.path(forResource:"Brand",ofType:"png")!)!
let mint=Color(red:0.33,green:0.96,blue:0.82)
struct Panel:View {
 @ObservedObject var m:Model
 @State var expected=""; @State var query=""; @State var offset=""; @State var value=""; @State var jump=""; @State var hover=false
 var body:some View {
 VStack(alignment:.leading,spacing:18){
 HStack {
 Image(nsImage:logo).resizable().frame(width:62,height:62)
 VStack(alignment:.leading){Text("Device Studio").font(.title.bold());Text("LOCAL WORKSPACE").font(.caption.bold()).foregroundStyle(mint)}
 Spacer()

 Picker("",selection:$m.tool){Text("Files").tag(0);Text("Converter").tag(1);Text("SH Editor").tag(2);Text("Device Link").tag(3)}.labelsHidden().pickerStyle(.segmented).frame(width:450)
 Button("Open…",systemImage:"folder"){m.pick()}.keyboardShortcut("o")
 Button("Compare…",systemImage:"square.split.2x1"){m.pick(true)}.buttonStyle(.borderedProminent)
 }.controlSize(.large)
 if m.tool==1 {ScrollView{Converter().padding()}}
 else if m.tool==2 {ScriptPage(m:m)}
 else if m.tool==3 {Dashboard(m:m)}
 else if let a=m.a {
 HStack {
 Text(a.url.lastPathComponent).bold().lineLimit(1).help(a.url.path)
 if let b=m.b {Text("vs").foregroundStyle(.secondary);Text(b.url.lastPathComponent).bold().lineLimit(1).help(b.url.path)}
 Spacer()
 Button("Export Report…",systemImage:"square.and.arrow.up"){
 let examples=m.diff?.ranges.prefix(1000).map{byteSummary(a.bytes,m.b?.bytes ?? [],$0)}.joined(separator:"\n") ?? ""
 let s="Device Studio • File snapshot\n"+a.report+"\n"+(m.b?.report ?? "")+"\n"+(m.diff?.report ?? "")
 m.save(Array((s+"\n"+(a.elf?.report ?? a.firmware?.report ?? a.explanation)+"\nChanged byte previews (first 10 per region, up to 1000 regions):\n"+examples).utf8),"BIN report.txt")
 }
 }
 Picker("",selection:$m.tab){
 if a.elf != nil {Text("ELF Guide").tag(8);if m.config != nil{Text("Settings").tag(9)}};if !binaryFields(a).isEmpty {Text("Settings").tag(7)};if !settings(a).isEmpty{Text("Settings").tag(6)};Text("Overview").tag(0);Text(a.firmware==nil ? "Explain & Code":"Firmware Guide").tag(5);Text("Readable Text").tag(1);Text("Verify").tag(2)
 if m.b != nil {Text("Differences").tag(3)}
 Text("Byte Studio").tag(4)
 }.labelsHidden().pickerStyle(.segmented)
 Group {
 ZStack(alignment:.topLeading) {
 Inspector(a:a,m:m).id(a.hashes[0]).opacity(m.tab==5 ? 1:0).allowsHitTesting(m.tab==5).accessibilityHidden(m.tab != 5)
 switch m.tab {
 case 9: if let f=m.config{ProgramOptions(m:m,file:f)}
 case 8: if let info=a.elf {ELFPage(info:info,m:m)}
 case 7: BinaryPage(m:m,file:a).id(a.hashes.first)
 case 6: SettingsPage(m:m,file:a).id(a.hashes.first)
 case 5: EmptyView()
 case 0: overview(a)
 case 1: strings(a)
 case 2: verify(a)
 case 3: if let b=m.b,let d=m.diff {compare(a,b,d)}
 default: editor(a)
 }
 }
 }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(20).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:18))
 } else {
 VStack(spacing:15){
 Image(nsImage:logo).resizable().frame(width:144,height:144)
 Text("Drop a file here to explore it").font(.largeTitle.bold())
 Text("Drop two files together to highlight their differences.").foregroundStyle(.secondary)
 Button("Choose Files…"){m.pick()}.buttonStyle(.borderedProminent).controlSize(.large)
 Text("Up to 128 MiB each  •  Files stay on your Mac").font(.callout).foregroundStyle(.secondary)
 }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.white.opacity(0.04),in:RoundedRectangle(cornerRadius:24)).overlay(RoundedRectangle(cornerRadius:24).stroke(hover ? mint:.purple.opacity(0.6),style:StrokeStyle(lineWidth:2,dash:[9])))
 }
 if m.tool != 3 { Text("Files → Byte Studio for byte editing • JSON or binary plist → Settings for named values • Script review never runs the script.").font(.callout).foregroundStyle(.secondary) }
 }.padding(26).frame(minWidth:1080,minHeight:810).background(LinearGradient(colors:[Color(red:0.12,green:0.12,blue:0.25),Color(red:0.035,green:0.06,blue:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)).preferredColorScheme(.dark).tint(.indigo)
 .disabled(m.busy).overlay{if m.busy {ProgressView("Reading files…").padding(30).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))}}
 .dropDestination(for:URL.self){urls,_ in guard (1...2).contains(urls.count),urls.allSatisfy({$0.isFileURL}) else{return false};m.load(urls);return true} isTargeted:{hover=$0}
 .onChange(of:m.a?.hashes){_,_ in expected="";query="";offset="";value="";jump=""}
 }
 func overview(_ a:FileInfo)->some View {
 ScrollView {
 VStack(alignment:.leading,spacing:19){
 if a.elf==nil && a.url.pathExtension.lowercased()=="bin" && binaryFields(a).isEmpty && settings(a).isEmpty {Text("No named settings found. This file has no supported settings layout. Byte matches alone cannot identify controls.").foregroundStyle(.orange)}
 Text("What is this file?").font(.title2.bold())
 Text(a.explanation).lineSpacing(4)
 Button(a.firmware==nil ? "Explore functions and code →":"Read the firmware guide →"){m.tab=5}.foregroundStyle(mint)
 ForEach([a]+[m.b].compactMap{$0},id:\.url){f in
 VStack(alignment:.leading,spacing:10){
 Text(f.url.path).foregroundStyle(mint).textSelection(.enabled)
 Text("\(f.bytes.count) bytes    •    \(f.firmware?.title ?? f.format)").font(.title3.bold())
 Text("First 16 bytes    "+f.bytes.prefix(16).map{lut[Int($0)]}.joined(separator:" ")).monospaced().textSelection(.enabled)
 Text("Zero bytes: \(f.zero)    •    Byte entropy: "+String(format:"%.2f / 8",f.entropy))
 GeometryReader{g in ZStack(alignment:.leading){Capsule().fill(.white.opacity(0.1));Capsule().fill(mint).frame(width:g.size.width*f.entropy/8)}}.frame(height:7)
 }.padding().background(.black.opacity(0.2),in:RoundedRectangle(cornerRadius:12))
 }
 Text("Format is a guess based on the opening bytes. Higher entropy means more varied byte values, not proof of encryption.")
 if let d=m.diff {Text(d.summary).bold().foregroundStyle(mint)}
 }.frame(maxWidth:.infinity,alignment:.leading)
 }
 }
 func strings(_ a:FileInfo)->some View {
 VStack(alignment:.leading){
 Text("First file • Printable ASCII runs of 4+ characters. Preview: 1 MB, 1,024 characters per run.").foregroundStyle(.secondary)
 TextField("Find a name, version or phrase",text:$query)
 let rows=a.strings.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}
 if rows.isEmpty {Text("No matching readable text.")}
 ScrollView{LazyVStack(alignment:.leading){ForEach(rows.indices,id:\.self){i in Text(rows[i]).monospaced().textSelection(.enabled)}}}
 }
 }
 func verify(_ a:FileInfo)->some View {
 ScrollView {
 VStack(alignment:.leading,spacing:14){
 Text("File fingerprints").font(.title2.bold())
 Text("Paste an expected checksum for the first file. Use SHA-256 when available. A match does not establish safety.")
 TextField("Expected SHA-256, MD5 or CRC32",text:$expected)
 let key=expected.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
 if !key.isEmpty {Text(a.hashes.contains(key) ? "✓ Matches the first file":"Does not match the first file").foregroundStyle(a.hashes.contains(key) ? mint:.orange)}
 ForEach(0..<3,id:\.self){i in
 Text(["SHA-256","MD5","CRC32"][i]).bold().foregroundStyle(mint)
 Text("A   "+a.hashes[i]).monospaced().textSelection(.enabled)
 if let b=m.b {Text("B   "+b.hashes[i]).monospaced().textSelection(.enabled);Text(a.hashes[i]==b.hashes[i] ? "Match":"Different").bold()}
 }
 }.frame(maxWidth:.infinity,alignment:.leading)
 }
 }
 func nav(_ n:Int)->some View {
 HStack {
 Button("‹ Page"){m.page-=1}.disabled(m.page==0)
 Text("\(m.page+1) / \(max(1,(n+255)/256))").monospacedDigit()
 Button("Page ›"){m.page+=1}.disabled((m.page+1)*256>=n)
 Spacer()
 TextField("Hex offset",text:$jump).frame(width:115)
 Button("Go"){if let i=parse(jump),i<n {m.page=i/256;offset=addr(i)}else{m.error("Enter an offset within this file.")}}
 }
 }
 func parse(_ s:String)->Int? {let t=s.uppercased();let v=t.hasPrefix("0X") ? String(t.dropFirst(2)):t;return v.allSatisfy{$0.isHexDigit} ? Int(v,radix:16):nil}
 func row(_ a:[UInt8],_ b:[UInt8]?,_ i:Int,_ end:Int,_ c:Color)->Text {
 var r=Text("")
 for j in i..<end {
 let x=j<a.count ? lut[Int(a[j])]:"--"
 let changed=b.map{j >= $0.count || j>=a.count || $0[j] != a[j]} ?? false
 r=r+Text(x+" ").foregroundColor(changed ? c:.white).bold(changed)
 }
 return r
 }
 func compare(_ a:FileInfo,_ b:FileInfo,_ d:Diff)->some View {
 VStack(alignment:.leading,spacing:10){
 Text(d.summary).font(.title3.bold()).foregroundStyle(mint)
 Text("Same positions compared • Insertions can shift later bytes. A dash means no byte exists.")
 if !d.ranges.isEmpty {
 HStack{
 Button("‹ Previous"){m.index-=1;m.page=d.ranges[m.index].lowerBound/256}.disabled(m.index==0)
 let r=d.ranges[m.index]
 Text("Region \(m.index+1)  •  "+addr(r.lowerBound)+" – "+addr(r.upperBound-1)).monospaced()
 Button("Next ›"){m.index+=1;m.page=d.ranges[m.index].lowerBound/256}.disabled(m.index+1>=d.ranges.count)
 if d.regions>d.ranges.count {Text("First 100,000 indexed")}
 }
 }
 if d.ranges.indices.contains(m.index) {
 let span=d.ranges[m.index]
 Text(byteSummary(a.bytes,b.bytes,span)).font(.system(size:13,design:.monospaced)).foregroundStyle(mint).textSelection(.enabled)
 }
 nav(d.size)
 ScrollView([.vertical,.horizontal]){
 VStack(alignment:.leading,spacing:5){
 HStack{Text("OFFSET    ");Text("A • \(a.bytes.count) bytes").foregroundStyle(.orange).frame(width:345,alignment:.leading);Text("B • \(b.bytes.count) bytes").foregroundStyle(mint)}
 ForEach(0..<16,id:\.self){k in
 let i=m.page*256+k*16
 if i<d.size {HStack{Text(addr(i)+"  ").foregroundStyle(.secondary);row(a.bytes,b.bytes,i,min(i+16,d.size),.orange).frame(width:345,alignment:.leading);row(b.bytes,a.bytes,i,min(i+16,d.size),mint)}}
 }
 }.font(.system(size:12,design:.monospaced)).fixedSize().textSelection(.enabled)
 }.id(m.page)
 }
 }
 func editor(_ a:FileInfo)->some View {
 VStack(alignment:.leading,spacing:10){
 Text("Byte Studio  •  Drag across 1–8 bytes, choose how to read them, then enter a value.").bold()
 nav(a.bytes.count)
 StudioPane(model:m,file:a,jump:$offset).id(a.hashes.first)
 Text("Byte meanings depend on the file format. A change can invalidate internal checksums. Saving opens the new copy.").foregroundStyle(.secondary)
 }
 }
}
class Delegate:NSObject,NSApplicationDelegate {
 let m=Model()
 var w:NSWindow!
 func applicationDidFinishLaunching(_ n:Notification){
 NSApp.applicationIconImage=logo
 let menu=NSMenu()
 for (name,items) in [("Device Studio",[("Quit Device Studio","terminate:","q")]),("Edit",[("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")])] {
 let sub=NSMenu(title:name);menu.addItem(withTitle:name,action:nil,keyEquivalent:"").submenu=sub
 for (t,s,k) in items{sub.addItem(withTitle:t,action:NSSelectorFromString(s),keyEquivalent:k)}
 }
 NSApp.mainMenu=menu
 w=NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:880),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
 w.title="Device Studio";w.appearance=NSAppearance(named:.darkAqua);w.isReleasedWhenClosed=false
 w.contentView=NSHostingView(rootView:Panel(m:m));w.center();w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
 }
 func application(_ application:NSApplication,open urls:[URL]){m.load(Array(urls.prefix(2)))}
 func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {m.confirm() ? .terminateNow:.terminateCancel}
 func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}
let app=NSApplication.shared,delegate=Delegate()
app.setActivationPolicy(.regular);app.delegate=delegate;app.run()
