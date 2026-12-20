import SwiftUI
struct ConfigPlan {
 let script:String,summary:String,file:FileInfo,ext:String
 init(_ file:FileInfo,_ changes:[String:String])throws{
 self.file=file
 if !binaryFields(file).isEmpty {
 let plan=try BinaryPlan(file,changes);script=plan.script;summary=plan.summary;ext="bin"
 }else{
 script=try generate(file,changes);ext="json"
 summary=settings(file).compactMap{item in
 guard let v=changes[item.key],v != item.value else{return nil}
 return plainName(item.key)+": "+item.value+" → "+v
 }.joined(separator:"\n")
 }
 }
 func test()throws->Data {
 let fm=FileManager.default,d=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
 try fm.createDirectory(at:d,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
 defer{try? fm.removeItem(at:d)}
 let input=d.appendingPathComponent("input"),out=d.appendingPathComponent("output"),sh=d.appendingPathComponent("settings.sh")
 try Data(file.bytes).write(to:input);try Data(script.utf8).write(to:sh)
 let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/sh");p.arguments=[sh.path,input.path,out.path]
 p.environment=["PATH":"/usr/bin:/bin"];p.standardInput=FileHandle.nullDevice
 try p.run();p.waitUntilExit()
 guard p.terminationStatus==0,try Data(contentsOf:input)==Data(file.bytes) else{throw problem("Test failed. Original unchanged.")}
 return try Data(contentsOf:out)
 }
}
extension Model {
 func attach(){
 let picker=NSOpenPanel();picker.message="Select the program’s own settings file. Its relationship to the ELF is not verified."
 guard picker.runModal() == .OK,let u=picker.url else{return}
 do{
 let f=try FileInfo.read(u)
 guard !settings(f).isEmpty || !binaryFields(f).isEmpty else{error("Choose a JSON object or binary plist with simple top-level values (up to 1 MiB).");return}
 config=f;draft=[:];plan=nil;preview=nil;tab=9
 }catch{self.error(error.localizedDescription)}
 }
 func testPlan(_ plan:ConfigPlan){
 testing=true
 DispatchQueue.global().async{
 let result=Result{try plan.test()}
 DispatchQueue.main.async{[self] in
 testing=false
 guard self.plan?.script==plan.script else{return}
 switch result {case .success(let data):preview=data;case .failure(let e):error(e.localizedDescription)}
 }
 }
 }
 func scanFile(_ f:FileInfo,_ batch:Int){
 guard let dir=Bundle.main.resourceURL?.appendingPathComponent("Scripts") else{return}
 let id=UUID();scanID=id;scanning=true;scanError=""
 scanner.async { [weak self] in
 guard let self,DispatchQueue.main.sync(execute:{self.scanID==id}) else{return}
 let r=Result{try analyse(f,batch,dir)}
 DispatchQueue.main.async { [self] in
 guard self.scanID==id else{return}
 self.scanning=false
 switch r {case .success(let v):self.analysis=v;case .failure(let e):self.scanError=e.localizedDescription}
 }
 }
 }
 func begin(_ f:FileInfo) {
 scanID=UUID();analysis=nil;scanError="";scanning=false
 guard f.elf?.valid==true else{return}
 let t=Int(f.bytes[16])+Int(f.bytes[17])
 if (1...3).contains(t){scanFile(f,0)}
 }
}
struct ProgramOptions:View {
 @ObservedObject var m:Model
 let file:FileInfo
 var body:some View{
 VStack(alignment:.leading,spacing:14){
 Text(file.url.lastPathComponent).font(.title2.bold())
 Text("You selected this file. Labels come from its keys; confirm supported values in the program’s documentation. The ELF is not modified.")
 ScrollView{
 LazyVStack(alignment:.leading,spacing:15){
 let rows=settings(file)+binaryFields(file)
 ForEach(rows,id:\.key){item in
 HStack{
 VStack(alignment:.leading){Text(plainName(item.key)).bold().help(item.key)
 Text(item.type+" • "+item.value).lineLimit(2).foregroundStyle(.secondary)}.frame(width:320,alignment:.leading)
 let binding=Binding(get:{m.draft[item.key] ?? item.value},set:{m.draft[item.key]=$0})
 if ["Boolean","Switch"].contains(item.type){Picker("",selection:binding){Text("On").tag("true");Text("Off").tag("false")}.pickerStyle(.segmented)}else{TextField(item.type,text:binding)}
 Button("Reset"){m.draft[item.key]=nil}
 }
 }
 }
 }
 Text("Scripts include settings data. Keep them private. Device Link tests on a temporary copy only.")
 HStack{Button("Choose another file"){m.attach()};Spacer()
 Button("Generate .sh for Device Link"){
 do{let p=try ConfigPlan(file,m.draft)
 guard m.confirm() else{return}
 m.dirty=false;m.review(p.script,"settings.sh");m.plan=p;m.preview=nil;m.tool=3
 }catch{m.error(error.localizedDescription)}
 }.buttonStyle(.borderedProminent).disabled(m.testing)
 }
 }
 }
}
struct PlanCard:View {
 @ObservedObject var m:Model
 let plan:ConfigPlan
 var body:some View {
 VStack(alignment:.leading,spacing:10){
 Text("Settings script • local test only").font(.title3.bold()).foregroundStyle(mint)
 Text("Source: "+plan.file.url.lastPathComponent+" • Uses Python 3. No remote commands.")
 ScrollView{Text(plan.summary).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(height:75)
 HStack{
 Button("Review .sh"){m.tool=2}
 Button("Save .sh"){m.save(Array(plan.script.utf8),"settings.sh")}
 Button(m.testing ? "Testing…":"Test on local copy"){m.testPlan(plan)}.disabled(m.testing).buttonStyle(.borderedProminent)
 if let d=m.preview {Button("Save tested copy…"){m.save(Array(d),"updated."+plan.ext)}}
 Spacer()
 Button("Back to settings"){m.tool=0;m.tab=9}
 }
 }.padding().background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
 }
}
func workflowTests(_ dir:URL)throws{
 let f=try FileInfo.read(dir.appendingPathComponent("practice.json"))
 let plan=try ConfigPlan(f,["brightness":"55"])
 let data=try plan.test(),obj=try JSONSerialization.jsonObject(with:data) as! [String:Any]
 precondition(obj["brightness"] as? Int==55)
 let g=try FileInfo.read(dir.appendingPathComponent("practice.bin"))
 let bin=try ConfigPlan(g,["showClock":"false"]).test()
 let values=try PropertyListSerialization.propertyList(from:bin,format:nil) as! [String:Any]
 precondition(values["showClock"] as? Bool==false)
 print("PASS Device Link generated JSON and binary plist copy tests")
}
