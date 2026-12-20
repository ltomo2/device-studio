import SwiftUI
import CryptoKit

struct Routine:Decodable {
 let name:String,address:String,length:Int,offset:Int,calls:[String]
 var meaning:String {
 let names=calls.map{$0.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"_"))}
 var notes=[String]()
 let rules:[([String],String)]=[
 (["printf","puts","fprintf","nslog","print"],"format or display text"),
 (["open","fopen","fread","read","fwrite","write","close"],"open or transfer data through files or streams"),
 (["malloc","free","calloc","realloc"],"manage temporary memory"),
 (["memcpy","memmove","memset"],"copy or fill blocks of memory"),
 (["strcmp","memcmp","strncmp"],"compare text or bytes"),
 (["strlen","strcpy","strcat","snprintf"],"measure or assemble text"),
 (["sin","cos","sqrt","pow"],"perform mathematical calculations"),
 (["time","gettimeofday","clock_gettime"],"read the time"),
 (["inflate","deflate","uncompress"],"process compressed data")]
 for (keys,description) in rules {
 let matches=names.filter{keys.contains($0)}
 if !matches.isEmpty {notes.append("• It may "+description+" ("+matches.joined(separator:", ")+").")}
 }
 return (["main","_main","entry"].contains(name) ? "This looks like a starting point for the program. ":"")+(notes.isEmpty ? "The names alone don’t tell us what this function does.":notes.joined(separator:"\n"))
 }
}
struct Scan:Decodable {
 let format:String,cpu:String,functions:[Routine]
 var family:String {
 if cpu.hasPrefix("AARCH64"){return "64-bit ARM (including Apple silicon)"}
 if cpu.hasPrefix("x86:LE:64"){return "64-bit Intel or AMD"}
 return cpu
 }
}
struct ResultSet {
 let scan:Scan,code:[Int:String],asm:[Int:String],batch:Int
}
func problem(_ text:String)->NSError {NSError(domain:"BIN Editor",code:2,userInfo:[NSLocalizedDescriptionKey:text])}
func analyse(_ a:FileInfo,_ batch:Int,_ scripts:URL)throws->ResultSet {
 let fm=FileManager.default
 let ghidra=ProcessInfo.processInfo.environment["GHIDRA_HOME"] ?? ""
 let path=ghidra.isEmpty ? "/Applications/Ghidra.app/Contents/Resources/support/analyzeHeadless" : ghidra+"/support/analyzeHeadless"
 guard fm.isExecutableFile(atPath:path) else {throw problem("Set GHIDRA_HOME to a Ghidra installation before analysis.")}
 let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
 try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
 defer {try? fm.removeItem(at:dir)}
 let file=dir.appendingPathComponent("input.bin")
 try writeNew(a.bytes,file)
 let p=Process()
 p.executableURL=URL(fileURLWithPath:path);p.currentDirectoryURL=dir
 let java=ProcessInfo.processInfo.environment["JAVA_HOME"] ?? ""
 p.environment=["PATH":(java.isEmpty ? "" : java+"/bin:")+"/usr/bin:/bin:/usr/sbin:/sbin","JAVA_HOME":java,"HOME":dir.path,"USER":"device-studio","TMPDIR":dir.path,"JAVA_TOOL_OPTIONS":"-Duser.home=\""+dir.path+"\""]
 p.arguments=[dir.path,"Inspect","-import",file.path,"-analysisTimeoutPerFile","150","-scriptPath",scripts.path,"-postScript","BinExplain.java",dir.path,String(batch),"-deleteProject"]
 let log=dir.appendingPathComponent("output.log")
 fm.createFile(atPath:log.path,contents:nil);let h=try FileHandle(forWritingTo:log)
 p.standardOutput=h;p.standardError=h;p.standardInput=FileHandle.nullDevice
 try p.run();p.waitUntilExit();try h.close()
 let url=dir.appendingPathComponent("index.json")
 guard p.terminationStatus==0,fm.fileExists(atPath:url.path) else {
 throw problem("No supported program was recognised. This doesn’t mean the file is damaged. Try Readable Text or compare it with a known copy.")
 }
 let scan=try JSONDecoder().decode(Scan.self,from:Data(contentsOf:url))
 var c=[Int:String](),s=[Int:String]()
 for i in scan.functions.indices where i/80==batch {
 func load(_ ext:String)->String { (try? String(contentsOf:dir.appendingPathComponent("\(i)."+ext),encoding:.utf8)) ?? "Not available" }
 c[i]=load("c");s[i]=load("asm")
 }
 return ResultSet(scan:scan,code:c,asm:s,batch:batch)
}
extension FileInfo {
 var explanation:String {
 if let fw=firmware {return fw.details+" "+fw.clues.prefix(3).joined(separator:" ")}
 let b=bytes
 if b.isEmpty {return "This file is empty. There are no bytes to inspect."}
 if format.contains("Mach-O"){return "This looks like a Mac or Apple program, library or component. Ghidra can look for routines and the operations they use."}
 if format=="ELF" {return "This looks like a program or library for Linux or an embedded device. The header may identify the processor."}
 if format.hasPrefix("MZ"){return "This could be a Windows program or library. The first two bytes alone do not confirm that."}
 if format.contains("ZIP") || format=="Gzip" {return "This looks like compressed or packaged data. It can hold other files. The outer bytes usually aren’t instructions."}
 if format.contains("image") || format=="GIF" {return "This looks like a picture, not a program. Its bytes describe the image and how to display it."}
 if format.contains("SQLite"){return "This resembles a database. It stores information in tables, rather than a sequence of instructions."}
 if format=="PDF" || format.contains("plist") || format.contains("RIFF"){return "The opening bytes resemble a \(format) file. This normally stores structured content rather than executable instructions."}
 if zero==b.count {return "Every byte is zero. This could be blank storage or padding. There is no identifiable program here."}
 let sample=b.prefix(8192)
 if sample.allSatisfy({(32...126).contains($0) || [9,10,13].contains($0)}) {return "The first \(sample.count) bytes look like plain text. Try Readable Text before using a decompiler."}
 return "A .bin name just means a sequence of bytes. No familiar header was recognised. This could be data, a fragment or raw firmware. "+(entropy>7.7 ? "The byte values are very varied. Compression and encryption can both look like this. ":"")+"We can’t reliably infer its purpose or processor from these clues."
 }
}
struct Inspector:View {
 let a:FileInfo
 @ObservedObject var m:Model
 var result:ResultSet? {m.analysis}
 @State private var selected=0
 @State private var mode=0
 @State private var search=""
 var running:Bool{m.scanning}
 var message:String{m.scanError}
 func start(_ batch:Int){m.scanFile(a,batch)}
 var body:some View {if let fw=a.firmware {FirmwarePage(fw:fw)} else {regular}}
 var regular:some View {
 VStack(alignment:.leading,spacing:12){
 HStack {
 Text("Inside the first file").font(.title2.bold())
 Spacer()
 if running {ProgressView().controlSize(.small);Text("Ghidra is reading a private copy…")}
 else if result == nil {Button("Analyse with Ghidra"){start(0)}.buttonStyle(.borderedProminent)}
 }
 if !message.isEmpty {Text(message).foregroundStyle(.orange).textSelection(.enabled)}
 if let r=result {
 Text("\(r.scan.format)   •   \(r.scan.family)   •   \(r.scan.functions.count) routines indexed (max 25,000)").foregroundStyle(mint)
 if r.scan.functions.indices.contains(selected) {
 HStack(alignment:.top,spacing:18){
 VStack {
 TextField("Find a function",text:$search)
 ScrollView{
 LazyVStack(alignment:.leading){
 ForEach(r.scan.functions.indices.filter{search.isEmpty || r.scan.functions[$0].name.localizedCaseInsensitiveContains(search)},id:\.self){i in
 Button {selected=i;mode=0} label:{Text(r.scan.functions[i].name).lineLimit(1).padding(6).frame(maxWidth:.infinity,alignment:.leading).background(i==selected ? Color.indigo:Color.clear,in:RoundedRectangle(cornerRadius:6))}.buttonStyle(.plain)
 }
 }
 }
 }.frame(width:215)
 VStack(alignment:.leading){
 Picker("",selection:$mode){Text("Plain English").tag(0);Text("Pseudocode").tag(1);Text("Assembly").tag(2)}.labelsHidden().pickerStyle(.segmented)
 let f=r.scan.functions[selected]
 Text("Memory: "+f.address+"    File: "+(f.offset<0 ? "unmapped":"0x"+addr(f.offset))+"    Body: \(f.length) bytes").font(.callout.monospaced()).textSelection(.enabled)
 if mode==0 {
 ScrollView {
 VStack(alignment:.leading,spacing:14){
 Text(f.name).font(.title3.bold())
 Text(f.meaning)
 Text("What it calls").bold().foregroundStyle(mint)
 Text(f.calls.isEmpty ? "No direct calls identified.":f.calls.joined(separator:", "))
 Text("This is an inference from names, not observed behaviour. Ghidra may invent names like FUN_… when labels are missing.").foregroundStyle(.secondary)
 }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
 }
 } else if selected/80 != r.batch {Button("Load this group of 80 functions"){start(selected/80)}.disabled(running)}
 else {
 Text(mode==1 ? "Approximate C, not original source.":"Memory address, bytes, instruction • up to 3,000 instructions").foregroundStyle(.secondary)
 ScrollView([.horizontal,.vertical]){Text((mode==1 ? r.code[selected]:r.asm[selected]) ?? "Unavailable").font(.system(size:13,design:.monospaced)).fixedSize().textSelection(.enabled)}.id("\(mode)-\(selected)")
 }
 }.frame(maxWidth:.infinity,alignment:.topLeading)
 }
 } else {Text("No functions identified. This does not prove the file contains no code.")}
 } else {
 Text(a.explanation).font(.title3).lineSpacing(5)
 Divider()
 Text("How to read the results").font(.headline).foregroundStyle(mint)
 Text("Functions are small jobs within a program. Select one to see clues about what it does. Pseudocode is a rough translation into C. Assembly shows the processor’s instructions.")
 Text("File offsets count bytes from the start of the file. Memory addresses are where code is loaded. They are not interchangeable.")
 Text("Ghidra runs locally without launching the file. A raw dump without a header may not be recognised.").foregroundStyle(.secondary)
 }
 }
 }
}