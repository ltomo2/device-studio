import Cocoa
import CryptoKit

func check(_ s:String) -> (String,String,Int) {
    let header = String(s.prefix(while: { $0 != "\n" }))
    let words = header.dropFirst(2).split(whereSeparator: { $0.isWhitespace }).map { String($0.split(separator:"/").last ?? "") }
    let shell = header.hasPrefix("#!") ? (words.first == "env" ? words.dropFirst().first : words.first) ?? "" : "bash"
    guard ["bash","sh","zsh"].contains(shell) else { return ("Unknown script type","Only Bash, sh and zsh can be checked.",-1) }
    if s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return ("Empty file","There’s nothing to check.",-1) }
    let p = Process(), input = Pipe(), err = Pipe()
    p.executableURL = URL(fileURLWithPath:"/bin/"+shell)
    p.arguments = shell == "zsh" ? ["-f","-n"] : ["-n"]
    p.environment = ["LC_ALL":"C","PATH":"/usr/bin:/bin","HOME":"/var/empty"]
    p.standardInput = input; p.standardError = err; p.standardOutput = FileHandle.nullDevice
    do { try p.run() } catch { return ("Check unavailable",error.localizedDescription,-1) }
    DispatchQueue.global().async {
        try? input.fileHandleForWriting.write(contentsOf:Data(s.utf8))
        try? input.fileHandleForWriting.close()
    }
    let msg = String(decoding:err.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
    p.waitUntilExit()
    let name = header.hasPrefix("#!") ? shell : "Bash assumed"
    if p.terminationStatus == 0 && msg.isEmpty { return ("No syntax errors found · "+name,"This checks the writing, not whether the script is safe to run.",0) }
    let n = msg.range(of:#"(?:line |:)[0-9]+"#,options:.regularExpression).flatMap { Int(msg[$0].filter{$0.isNumber}) } ?? -1
    let hint = msg.contains("end of file") || msg.contains("EOF") ? "Check for a missing closing quote or unfinished block." : "Check this line and the one before it."
    return ("Needs a look"+(n>0 ? " near line \(n)" : "")+" · "+name,hint+"  "+String(msg.prefix(280)),n)
}
import Cocoa

struct Change {
    let old:Range<Int>, new:Range<Int>
}
func lines(_ data:Data)->[String] {
    var result=[String](), start=0
    for i in data.indices where data[i]==10 {
        let cr=i>start && data[i-1]==13
        result.append(String(decoding:data[start..<(cr ? i-1:i)],as:UTF8.self)+(cr ? "  ⟨CRLF⟩":""))
        start=i+1
    }
    if start<data.count { result.append(String(decoding:data[start...],as:UTF8.self)+"  ⟨no final newline⟩") }
    return result
}
func differences(_ a:Data,_ b:Data)throws->[Change] {
    if a==b {return []}
    let fm=FileManager.default, dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? fm.removeItem(at:dir) }
    let x=dir.appendingPathComponent("first"), y=dir.appendingPathComponent("second")
    try a.write(to:x);try b.write(to:y)
    let p=Process(),pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/diff");p.arguments=[x.path,y.path];p.environment=["LC_ALL":"C"]
    p.standardOutput=pipe;try p.run()
    let raw=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
    guard p.terminationStatus==1 else {throw CocoaError(.fileReadUnknown)}
    var changes=[Change]()
    for row in raw.split(separator:10) where (48...57).contains(row.first ?? 0) {
        let t=String(decoding:row,as:UTF8.self)
        guard let op=t.firstIndex(where:{"acd".contains($0)}) else {continue}
        func span(_ part:Substring,_ empty:Bool)->Range<Int> {
            let ns=part.split(separator:",").compactMap{Int($0)}
            let n=ns.first ?? 0
            return empty ? n..<n : (n-1)..<(ns.last ?? n)
        }
        changes.append(Change(old:span(t[..<op],t[op]=="a"),new:span(t[t.index(after:op)...],t[op]=="d")))
    }
    guard !changes.isEmpty else {throw CocoaError(.fileReadUnknown)}
    return changes
}
func compareTests() throws {
    func test(_ a:String,_ b:String,_ expected:[String]) throws {
        let x=Data(a.utf8),y=Data(b.utf8),changes=try differences(x,y)
        let actual=changes.map{"\($0.old.lowerBound):\($0.old.count)/\($0.new.lowerBound):\($0.new.count)"}
        precondition(actual==expected)
        var r=lines(x);let target=lines(y)
        for c in changes.reversed(){r.replaceSubrange(c.old,with:target[c.new])}
        precondition(r==target)
    }
    try test("a","a",[]);try test("","a\nb\n",["0:0/0:2"]);try test("a\n","",["0:1/0:0"])
    try test("a\nb\nc\n","a\nB\nc\nd\n",["1:1/1:1","3:0/3:1"])
    try test("a\n","a",["0:1/0:1"]);try test("é\r\n","é\n",["0:1/0:1"])
    try test("x\ny\n","1c2\n",["0:2/0:1"])
    print("7 comparison tests passed")
}
import SwiftUI
struct ScriptPage:View {
 @ObservedObject var m:Model
 @State var comparison=""
 func compare(){
 let p=NSOpenPanel()
 guard p.runModal() == .OK,let u=p.url else{return}
 do{
 let a=Data(m.source.utf8),b=try Data(contentsOf:u)
 guard b.count<=1048576,String(data:b,encoding:.utf8) != nil else{m.error("Use a UTF-8 script up to 1 MiB.");return}
 let x=lines(a),y=lines(b),diff=try differences(a,b)
 comparison=diff.isEmpty ? "Identical":diff.prefix(500).map{item in
 item.old.map{"− \($0+1)  "+x[$0]}.joined(separator:"\n")+"\n"+item.new.map{"+ \($0+1)  "+y[$0]}.joined(separator:"\n")
 }.joined(separator:"\n")
 }catch{m.error(error.localizedDescription)}
 }
 var body:some View {
 VStack(alignment:.leading,spacing:14){
 HStack{Text(m.scriptName).font(.title2.bold());Spacer()
 Button("Compare scripts…"){compare()}
 Button("Save .sh copy…"){
 let p=NSSavePanel();p.nameFieldStringValue=m.scriptName
 if p.runModal() == .OK,let u=p.url {do{try writeNew(Array(m.source.utf8),u);m.dirty=false;m.status="Saved "+u.path}catch{m.error(error.localizedDescription)}}
 }.buttonStyle(.borderedProminent)}
 TextEditor(text:Binding(get:{m.source},set:{m.plan=nil;m.preview=nil;m.source=$0;m.dirty=true;comparison=""})).font(.system(size:14,design:.monospaced)).scrollContentBackground(.hidden).padding().background(.black.opacity(0.35),in:RoundedRectangle(cornerRadius:14))
 Text(m.status).foregroundStyle(mint).textSelection(.enabled)
 if !comparison.isEmpty {Text("First 500 differing sections").bold();ScrollView{Text(comparison).monospaced().textSelection(.enabled)}.frame(maxHeight:210)}
 }.task(id:m.source){
 let s=m.source
 try? await Task.sleep(nanoseconds:350000000)
 if Task.isCancelled{return}
 let result=await Task.detached{check(s)}.value
 if !Task.isCancelled {m.status=result.0+" — "+result.1}
 }
 }
}
func studioTests(_ dir:URL)throws{
 try compareTests()
 let b:[UInt8]=[232,3,0,0,0,0,192,63,72,101,108,108,111,0,0,0]
 precondition(known(b).count==3 && known([]).isEmpty)
 for (v,p,n) in [("1000",0,2),("1.5",4,4),("Hello",8,5)]{precondition(matches(b,v).contains{$0.pos==p && $0.n==n && $0.le})}
 precondition(matches([3,232],"1000").contains{!$0.le && $0.n==2})
 precondition(matches([255,254],"-2").contains{$0.k == .signed && !$0.le})
 precondition(known(Array("GIF89a".utf8)+[1,0,2,0,0,0,0]).count==2)
 precondition(known([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]+Array(repeating:0,count:17)).count==3)
 var esp=Array(repeating:UInt8(0),count:32);esp[0]=233;esp[1]=3;esp[12]=9
 precondition(known(esp).count==2 && simulate("whoami")=="demo")
 let u=dir.appendingPathComponent("practice.json")
 try writeNew(Array("{\"name\":\"Desk\",\"enabled\":true,\"brightness\":40,\"nested\":{\"keep\":1}}\n".utf8),u)
 let f=try FileInfo.read(u)
 let s=try generate(f,["brightness":"65","enabled":"false","name":"Desk lamp"])
 precondition(check(s).2==0)
 try writeNew(Array(s.utf8),dir.appendingPathComponent("changes.sh"))
 print("PASS recognition, search, demo, generated JSON script syntax")
}
