import SwiftUI
struct Entry:Identifiable {
 let id:URL,folder:Bool,size:Int
 var archive:Bool{[".zip",".tar",".tgz",".tar.gz",".tar.xz",".tar.bz2"].contains{id.lastPathComponent.lowercased().hasSuffix($0)}}
}
func browse(_ dir:URL,_ query:String)throws->([Entry],String){
 let fm=FileManager.default
 let keys:[URLResourceKey]=[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.isDirectoryKey]
 var result=[Entry](),seen=0,issues=0
 _=try dir.checkResourceIsReachable()
 guard let walk=fm.enumerator(at:dir,includingPropertiesForKeys:keys,options:query.isEmpty ? [.skipsSubdirectoryDescendants]:[],errorHandler:{_,_ in issues+=1;return true}) else{throw problem("Folder unavailable.")}
 for case let url as URL in walk {
 seen+=1
 if seen>30000 || result.count>=2000 {break}
 guard let v=try? url.resourceValues(forKeys:Set(keys)),v.isSymbolicLink != true,v.isDirectory==true || v.isRegularFile==true else{walk.skipDescendants();issues+=1;continue}
 if query.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(query){result.append(Entry(id:url,folder:v.isDirectory==true,size:v.fileSize ?? 0))}
 }
 result.sort{$0.folder != $1.folder ? $0.folder:$0.id.lastPathComponent.localizedStandardCompare($1.id.lastPathComponent) == .orderedAscending}
 return (result,"\(result.count) items • \(issues) skipped"+(seen>30000 || result.count>=2000 ? " • Preview limit reached":""))
}
func copyItem(_ u:URL,_ dest:URL)throws{
 let v=try u.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey])
 guard v.isSymbolicLink != true,v.isRegularFile==true else{throw problem("Choose a regular file.")}
 try FileManager.default.copyItem(at:u,to:dest)
}
func unpack(_ u:URL,_ dir:URL)throws->String{
 guard let script=Bundle.main.url(forResource:"unpack",withExtension:"py") else{throw problem("Extractor missing")}
 let p=Process(),o=Pipe()
 p.executableURL=URL(fileURLWithPath:"/usr/bin/python3");p.arguments=["-I",script.path,u.path,dir.path];p.standardOutput=o;p.standardError=o
 try p.run();let s=String(decoding:o.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self);p.waitUntilExit()
 guard p.terminationStatus==0 else{throw problem(s)}
 return clean(s)
}
struct BrowserPane:View {
 @State var root:URL?
 @State var folder:URL?
 @State var rows=[Entry]()
 @State var query=""
 @State var status="Choose a local folder or a device share mounted in Finder."
 @State var busy=false
 @State var remote=false
 func scan(_ u:URL,_ q:String=""){
 folder=u;query=q;busy=true;rows=[];status="Reading folder…"
 DispatchQueue.global().async{
 let r=Result{try browse(u,q)}
 DispatchQueue.main.async{busy=false;switch r{case .success(let pair):rows=pair.0;status=pair.1;case .failure(let e):status=e.localizedDescription}}
 }
 }
 func pick(){
 let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false
 if p.runModal() == .OK,let u=p.url{root=u;scan(u)}
 }
 func transfer(_ row:Entry,_ extract:Bool){
 let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.prompt=extract ? "Extract here":"Copy here";p.directoryURL=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
 guard p.runModal() == .OK,let dir=p.url else{return}
 guard (try? dir.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal)==true else{status="Select a local destination on your Mac.";return}
 busy=true;status=extract ? "Extracting into a new folder…":"Copying…"
 DispatchQueue.global().async{
 let r=Result{()->String in
 if extract{return try unpack(row.id,dir)}
 let dest=dir.appendingPathComponent(row.id.lastPathComponent)
 try copyItem(row.id,dest);return dest.path
 }
 DispatchQueue.main.async{busy=false;switch r{case .success(let path):status="Saved: "+path;case .failure(let e):status=e.localizedDescription}}
 }
 }
 var body:some View{
 VStack(alignment:.leading,spacing:12){
 Picker("",selection:$remote){Text("Finder folders & shares").tag(false);Text("SFTP transfer").tag(true)}.labelsHidden().pickerStyle(.segmented)
 if remote {TransferPane().frame(minHeight:500)}
 else{
 Text("For a network share, connect in Finder with ⌘K first. Raw TCP is separate. Copies and extracted files go to a local folder you choose.").foregroundStyle(.secondary)
 HStack{Button("Choose Folder…",systemImage:"folder"){pick()}.buttonStyle(.borderedProminent)
 Button("Up"){if let u=folder{scan(u.deletingLastPathComponent())}}.disabled(folder?.standardizedFileURL.path==root?.standardizedFileURL.path)
 TextField("Search names in this folder and subfolders",text:$query).onSubmit{if let u=folder,!busy{scan(u,query)}}
 Button("Search"){if let u=folder{scan(u,query)}}.disabled(folder==nil)
 Button("Reset"){if let u=folder{scan(u)}}}
 Text(folder?.path ?? "No folder selected").lineLimit(1).truncationMode(.middle)
 Text(status).foregroundStyle(accent).textSelection(.enabled)
 ScrollView{
 LazyVStack(alignment:.leading,spacing:9){
 ForEach(rows){item in
 HStack{Image(systemName:item.folder ? "folder.fill":item.archive ? "archivebox":"doc").foregroundStyle(accent)
 VStack(alignment:.leading){Text(item.id.lastPathComponent).lineLimit(1);Text(item.id.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)}
 Spacer()
 if item.folder{Button("Open"){scan(item.id)}}
 else{Text(ByteCountFormatter.string(fromByteCount:Int64(item.size),countStyle:.file)).foregroundStyle(.secondary)
 if item.archive{Button("Extract…"){transfer(item,true)}}
 Button("Copy to Mac…"){transfer(item,false)}}
 }.padding(8).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
 }
 }
 }.frame(height:310)
 }
 }.disabled(busy)
 }
}
func browserTests(_ dir:URL)throws{
 let target=dir.appendingPathComponent("source")
 let result=try browse(target,"hello")
 precondition(result.0.count==1 && result.0[0].id.lastPathComponent=="Hello.txt")
 let dest=dir.appendingPathComponent("copy.txt")
 try copyItem(result.0[0].id,dest)
 do{try copyItem(result.0[0].id,dest);fatalError()}catch{}
 for ext in ["zip","tar.gz"]{
 let path=try unpack(target.appendingPathComponent("example."+ext),dir)
 let b=try Data(contentsOf:URL(fileURLWithPath:path).appendingPathComponent("Hello.txt"))
 precondition(b==Data("hello".utf8))
 }
 do{_=try unpack(target.appendingPathComponent("bad.zip"),dir);fatalError()}catch{}
 print("PASS recursive search, no overwrite, ZIP, TAR.GZ, rejected unsafe archive")
}
