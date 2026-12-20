import SwiftUI
import CryptoKit
func binaryFields(_ f:FileInfo)->[Setting]{
 guard f.bytes.count<=1048576,f.bytes.starts(with:"bplist00".utf8),
 let dict=try? PropertyListSerialization.propertyList(from:Data(f.bytes),format:nil) as? [String:Any],dict.count<=500 else{return []}
 return dict.keys.sorted().compactMap {key in
 if let s=dict[key] as? String{return Setting(key:key,value:s,type:"Text")}
 guard let n=dict[key] as? NSNumber else{return nil}
 if CFGetTypeID(n)==CFBooleanGetTypeID(){return Setting(key:key,value:n.boolValue ? "true":"false",type:"Switch")}
 let t=String(cString:n.objCType)
 return Setting(key:key,value:n.stringValue,type:["f","d"].contains(t) ? "Decimal":"Integer")
 }
}
func plainName(_ key:String)->String {
 let s=key.replacingOccurrences(of:"([a-z0-9])([A-Z])",with:"$1 $2",options:.regularExpression).replacingOccurrences(of:"_",with:" ")
 return s.prefix(1).uppercased()+s.dropFirst()
}
struct BinaryPlan {
 let file:FileInfo,script:String,result:Data,summary:String
 init(_ f:FileInfo,_ changes:[String:String])throws{
 let fields=binaryFields(f)
 guard !fields.isEmpty,var dict=try PropertyListSerialization.propertyList(from:Data(f.bytes),format:nil) as? [String:Any] else{throw problem("No supported settings.")}
 var rows=[String]()
 for item in fields {
 guard let v=changes[item.key],v != item.value else{continue}
 switch item.type {
 case "Text":dict[item.key]=v
 case "Switch":guard let x=Bool(v) else{throw problem("Choose On or Off.")};dict[item.key]=x
 case "Integer":guard let x=Int64(v) else{throw problem(item.key+" needs a whole number.")};dict[item.key]=x
 default:guard let x=Double(v),x.isFinite else{throw problem(item.key+" needs a finite number.")};dict[item.key]=x
 }
 rows.append(plainName(item.key)+": "+item.value+" → "+v)
 }
 guard !rows.isEmpty else{throw problem("Change at least one setting.")}
 let bytes=try PropertyListSerialization.data(fromPropertyList:dict,format:.binary,options:0)
 guard bytes.count<=1048576 else{throw problem("Result exceeds 1 MiB.")}
 file=f;result=bytes;summary=rows.joined(separator:"\n")
 script="""
 #!/bin/sh
 # Device Studio: binary property list. Contains a complete copy; keep private.
 # Usage: sh settings.sh original.bin new.bin
 set -eu
 [ "$#" -eq 2 ] || { echo 'Supply the original and a new filename.'; exit 2; }
 /usr/bin/python3 -I - "$1" "$2" <<'STUDIO_DATA'
 import hashlib,base64,sys,pathlib,os,plistlib
 os.umask(0o077)
 src=pathlib.Path(sys.argv[1]).read_bytes()
 if hashlib.sha256(src).hexdigest().upper() != '\(f.hashes[0])':
     raise SystemExit('Source mismatch. Nothing saved.')
 data=base64.b64decode('''\(bytes.base64EncodedString(options:.lineLength76Characters))''')
 if not isinstance(plistlib.loads(data),dict): raise SystemExit('Invalid settings')
 if hashlib.sha256(data).hexdigest() != '\(SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined())':
     raise SystemExit('Output mismatch.')
 with open(sys.argv[2],'xb') as dest: dest.write(data)
 print('Created a new binary settings file.')
 STUDIO_DATA

 """
 }
 func applyDemo()throws->Data{
 let fm=FileManager.default,dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
 try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
 defer{try? fm.removeItem(at:dir)}
 let original=dir.appendingPathComponent("original.bin"),output=dir.appendingPathComponent("new.bin"),sh=dir.appendingPathComponent("settings.sh")
 try Data(file.bytes).write(to:original);try Data(script.utf8).write(to:sh)
 let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/sh");p.arguments=[sh.path,original.path,output.path]
 p.environment=["PATH":"/usr/bin:/bin"];p.standardInput=FileHandle.nullDevice
 try p.run();p.waitUntilExit()
 guard p.terminationStatus==0,try Data(contentsOf:output)==result,try Data(contentsOf:original)==Data(file.bytes) else{throw problem("Could not verify the demo output. No settings applied.")}
 return result
 }
}
struct BinaryPage:View {
 @ObservedObject var m:Model
 let file:FileInfo
 @State var draft=[String:String]()
 func plan(_ demo:Bool){
 do{let p=try BinaryPlan(file,draft)
 if demo {m.applyDemo(p)}else{m.review(p.script,"settings.sh")}
 }catch{m.error(error.localizedDescription)}
 }
 var body:some View{
 let fields=binaryFields(file)
 let changed=fields.filter{(draft[$0.key] ?? $0.value) != $0.value}
 VStack(alignment:.leading,spacing:12){
 Text("Binary settings").font(.title2.bold())
 Text("These names come from the file. Only simple top-level values are editable. The file doesn’t specify valid ranges or device behaviour.")
 ScrollView{
 LazyVStack(alignment:.leading,spacing:14){
 ForEach(fields,id:\.key){item in
 HStack{
 VStack(alignment:.leading){Text(plainName(item.key)).bold().help(item.key);Text(item.type+" • Current: "+item.value).foregroundStyle(.secondary).lineLimit(2)}.frame(width:330,alignment:.leading)
 let b=Binding(get:{draft[item.key] ?? item.value},set:{draft[item.key]=$0})
 if item.type=="Switch"{Picker("",selection:b){Text("On").tag("true");Text("Off").tag("false")}.pickerStyle(.segmented)}else{TextField(item.type,text:b)}
 Button("Reset"){draft[item.key]=nil}.disabled(b.wrappedValue==item.value)
 }
 }
 }
 }
 Text("The script contains the full updated file. Keep it private. Demo changes stay on this Mac.")
 HStack{
 Text("\(changed.count) changed")
 Spacer()
 Button("Review .sh"){plan(false)}
 Button("Generate & apply to local demo"){plan(true)}.buttonStyle(.borderedProminent)
 }.disabled(changed.isEmpty || m.applying)
 }
 }
}
extension Model {
 func applyDemo(_ p:BinaryPlan){
 guard !applying else{return}
 applying=true;tool=3;demoMessage="Applying to a private local copy…"
 DispatchQueue.global().async {
 let r=Result{try p.applyDemo()}
 DispatchQueue.main.async { [self] in
 applying=false
 switch r {
 case .success(let data):previousDemo=Data(p.file.bytes);demo=data;demoMessage="Applied and verified • "+p.file.url.lastPathComponent+"\n"+p.summary
 case .failure(let e):demoMessage=e.localizedDescription
 }
 }
 }
 }
}
func binaryTests(_ d:URL)throws{
 let obj:[String:Any]=["displayName":"Desk","refreshSeconds":30,"showClock":true,"scale":1.5,"nested":["keep":1]]
 let input=try PropertyListSerialization.data(fromPropertyList:obj,format:.binary,options:0)
 let u=d.appendingPathComponent("practice.bin");try input.write(to:u)
 let f=try FileInfo.read(u)
 precondition(binaryFields(f).count==4 && binaryFields(FileInfo(u,[233,3,0])).isEmpty)
 do{_=try BinaryPlan(f,["refreshSeconds":"abc"]);fatalError()}catch{}
 let p=try BinaryPlan(f,["displayName":"Study","refreshSeconds":"15","showClock":"false","scale":"2.5"])
 try Data(p.script.utf8).write(to:d.appendingPathComponent("settings.sh"))
 let out=try p.applyDemo(),dict=try PropertyListSerialization.propertyList(from:out,format:nil) as! [String:Any]
 precondition(dict["displayName"] as? String=="Study" && dict["showClock"] as? Bool==false && dict["refreshSeconds"] as? Int==15 && dict["scale"] as? Double==2.5 && (dict["nested"] as? [String:Int])?["keep"]==1)
 print("PASS binary settings and actual generated script demo")
}
