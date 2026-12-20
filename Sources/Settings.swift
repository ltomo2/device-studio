import SwiftUI
import CryptoKit
struct Setting {
 let key:String,value:String,type:String
}
func settings(_ file:FileInfo)->[Setting] {
 guard file.bytes.count<=1048576,let d=try? JSONSerialization.jsonObject(with:Data(file.bytes)) as? [String:Any],d.count<=500 else{return []}
 return d.keys.sorted().compactMap {key in
 if let s=d[key] as? String {return Setting(key:key,value:s,type:"Text")}
 if let n=d[key] as? NSNumber {
 let boolean=CFGetTypeID(n)==CFBooleanGetTypeID()
 return Setting(key:key,value:boolean ? (n.boolValue ? "true":"false"):n.stringValue,type:boolean ? "Boolean":"Number")
 }
 return nil
 }
}
func generate(_ file:FileInfo,_ changes:[String:String])throws->String {
 var edits=[String:Any]()
 for field in settings(file) {
 guard let v=changes[field.key],v != field.value else{continue}
 if field.type=="Text" {edits[field.key]=v}
 else if field.type=="Boolean" && ["true","false"].contains(v){edits[field.key]=v=="true"}
 else if field.type=="Number",let n=try? JSONSerialization.jsonObject(with:Data(v.utf8),options:.fragmentsAllowed) as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),n.doubleValue.isFinite {edits[field.key]=n}
 else{throw problem("Check the value for "+field.key)}
 }
 guard !edits.isEmpty else{throw problem("Change at least one setting first.")}
 let payload=try JSONSerialization.data(withJSONObject:edits,options:.sortedKeys).base64EncodedString()
 return """
 #!/bin/sh
 # Device Studio: make a new JSON file. Run: sh changes.sh original.json new.json
 set -eu
 if [ "$#" -ne 2 ]; then echo 'Usage: sh changes.sh original.json new.json'; exit 2; fi
 /usr/bin/python3 -I - "$1" "$2" <<'DEVICE_STUDIO'
 import base64,hashlib,json,sys,pathlib,os
 os.umask(0o077)
 source=pathlib.Path(sys.argv[1]).read_bytes()
 if hashlib.sha256(source).hexdigest().upper() != '\(file.hashes[0])':
     raise SystemExit('Wrong or changed source file. No output written.')
 def unique(pairs):
     if len(dict(pairs))!=len(pairs): raise ValueError('Duplicate JSON keys')
     return dict(pairs)
 import decimal
 obj=json.loads(source,object_pairs_hook=unique,parse_float=decimal.Decimal)
 updates=json.loads(base64.b64decode('\(payload)'),parse_float=decimal.Decimal)
 obj.update(updates)
 def render(x):
     if isinstance(x,decimal.Decimal): return str(x)
     if isinstance(x,dict): return '{'+', '.join(json.dumps(k)+': '+render(v) for k,v in x.items())+'}'
     if isinstance(x,list): return '['+', '.join(map(render,x))+']'
     return json.dumps(x,allow_nan=False)
 result=render(obj)+'\\n'
 with open(sys.argv[2],'x',encoding='utf8') as out: out.write(result)
 print('Saved a new JSON copy.')
 DEVICE_STUDIO

 """
}
struct SettingsPage:View {
 @ObservedObject var m:Model
 let file:FileInfo
 @State var draft=[String:String]()
 var body:some View {
 let items=settings(file)
 VStack(alignment:.leading,spacing:14){
 Text("Named settings").font(.title2.bold())
 Text("Edit top-level JSON values. Only changed settings go into the script. Formatting may change. Keep the script private if values are sensitive.")
 ScrollView{
 LazyVStack(alignment:.leading,spacing:12){
 ForEach(items,id:\.key){row in
 HStack{
 VStack(alignment:.leading){Text(row.key).bold();Text(row.type+" • "+row.value).lineLimit(1).foregroundStyle(.secondary)}.frame(width:300,alignment:.leading)
 let binding=Binding(get:{draft[row.key] ?? row.value},set:{draft[row.key]=$0})
 if row.type=="Boolean"{Picker("",selection:binding){Text("On").tag("true");Text("Off").tag("false")}.pickerStyle(.segmented)}else{TextField(row.type,text:binding)}
 Button("Reset"){draft[row.key]=nil}.disabled(binding.wrappedValue==row.value)
 }
 }
 }
 }
 HStack{Button("Review .sh"){do{let s=try generate(file,draft);m.review(s,"changes.sh")}catch{m.error(error.localizedDescription)}}.buttonStyle(.borderedProminent)
 Text("Creates a new local file only. Requires Python 3 on the Mac.")}
 }
 }
}
