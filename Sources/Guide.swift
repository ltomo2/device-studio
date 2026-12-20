import SwiftUI
struct Pick {
 let pos:Int,n:Int,k:Kind,le:Bool,label:String
 init(_ p:Int,_ size:Int,_ type:Kind,_ little:Bool,_ title:String){pos=p;n=size;k=type;le=little;label=title}
 func describe(_ b:[UInt8])->String {
 let order=n==1 || k == .ascii ? "":le ? "  little endian":"  big endian"
 return label+" = "+k.decode(Array(b[pos..<pos+n]),le)+"   •   0x"+addr(pos)+"   •   \(n) bytes"+order
 }
}
func known(_ b:[UInt8])->[Pick] {
 if b.count>=33 && b.starts(with:[137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]){
 return [Pick(16,4,.unsigned,false,"PNG width"),Pick(20,4,.unsigned,false,"PNG height"),Pick(24,1,.unsigned,false,"PNG bit depth")]
 }
 if b.count>=13 && ["GIF87a","GIF89a"].contains(String(decoding:b.prefix(6),as:UTF8.self)){
 return [Pick(6,2,.unsigned,true,"GIF width"),Pick(8,2,.unsigned,true,"GIF height")]
 }
 if b.count>=32 && b[0]==233 && (1...16).contains(b[1]) && b[12]==9 && b[13]==0 && b[23]<=1 {
 return [Pick(12,2,.unsigned,true,"Likely ESP32-S3 chip ID"),Pick(1,1,.unsigned,true,"Image segment count")]
 }
 if b==[232,3,0,0,0,0,192,63,72,101,108,108,111,0,0,0] {
 return [Pick(0,2,.unsigned,true,"Practice number"),Pick(4,4,.float,true,"Practice decimal"),Pick(8,5,.ascii,true,"Practice text")]
 }
 return []
}
func matches(_ b:[UInt8],_ query:String)->[Pick] {
 let q=clean(query)
 guard !q.isEmpty,q.utf8.count<=64 else{return []}
 let data=Data(b)
 var result=[Pick]()
 func find(_ kind:Kind,_ n:Int,_ le:Bool,_ title:String){
 guard n>0,n<=8,let bytes=kind.encode(q,n,le) else{return}
 let needle=Data(bytes)
 var p=0
 for _ in 0..<30 {
 guard p<data.count,let hit=data.range(of:needle,in:p..<data.count) else{break}
 result.append(Pick(hit.lowerBound,n,kind,le,title));p=hit.lowerBound+1
 }
 }
 find(.ascii,q.utf8.count,true,"Text")
 for le in [true,false] {
 for n in [1,2,4,8] where n>1 || le {find(q.hasPrefix("-") ? .signed:.unsigned,n,le,"Integer")}
 find(.float,4,le,"Float32");find(.double,8,le,"Float64")
 }
 return result.sorted{$0.pos==$1.pos ? $0.n<$1.n:$0.pos<$1.pos}
}
struct Guide:View {
 let bytes:[UInt8],choose:(Pick)->Void
 @State var query=""
 @State var hits=[Pick]()
 @State var busy=false
 @State var searched=false
 @Environment(\.dismiss) var dismiss
 func rows(_ items:[Pick])->some View {
 ForEach(items.indices,id:\.self){i in
 Button {choose(items[i]);dismiss()} label:{
 HStack{Text(items[i].describe(bytes)).font(.system(size:13,design:.monospaced));Spacer();Image(systemName:"chevron.right")}.padding(9).background(Color.indigo.opacity(0.22),in:RoundedRectangle(cornerRadius:9))
 }.buttonStyle(.plain)
 }
 }
 func search(){
 guard !busy else{return};let s=query;busy=true
 DispatchQueue.global(qos:.userInitiated).async {
 let r=matches(bytes,s)
 DispatchQueue.main.async {hits=r;searched=true;busy=false}
 }
 }
 var body:some View {
 VStack(alignment:.leading,spacing:12){
 HStack{Text("Find a value").font(.title.bold());Spacer();Button("Close"){dismiss()}}
 Text("Choose a result to set position, width, type and byte order. No bytes are changed.")
 HStack{TextField("Known number or short text, e.g. 1000 or Hello",text:$query).onSubmit{search()}.disabled(busy)
 Button(busy ? "Searching…":"Find"){search()}.disabled(busy || clean(query).isEmpty).buttonStyle(.borderedProminent)}
 ScrollView{
 VStack(alignment:.leading,spacing:8){
 if searched {
 Text(hits.isEmpty ? "No direct encoding found.":"Possible matches • first 30 per encoding").font(.headline)
 Text("Positive numbers may also be signed. Matching bytes don’t prove a field’s purpose.").foregroundStyle(.secondary)
 rows(hits)
 }
 let fields=known(bytes)
 Text(fields.isEmpty ? "No recognised layout. Search for a number you already know.":"Recognised fields").font(.headline)
 rows(fields)
 }.frame(maxWidth:.infinity,alignment:.leading)
 }
 }.padding(22).frame(width:680,height:480).preferredColorScheme(.dark)
 }
}
