import SwiftUI
func hex(_ a:[UInt8])->String {a.map{String(format:"%02X",$0)}.joined(separator:" ")}
func clean(_ s:String)->String{s.trimmingCharacters(in:.whitespacesAndNewlines)}
func parse(_ s:String)->[UInt8]? {
 let t=s.lowercased().replacingOccurrences(of:"0x",with:"").filter{!$0.isWhitespace && $0 != ","}
 guard !t.isEmpty,t.count<=16,t.count%2==0,t.allSatisfy({$0.isHexDigit}) else{return nil}
 var result=[UInt8](),v=t[...]
 while !v.isEmpty {guard let x=UInt8(v.prefix(2),radix:16) else{return nil};result.append(x);v=v.dropFirst(2)}
 return result
}
enum Kind:String,CaseIterable {
 case unsigned="Positive whole number",signed="Signed whole number",float="Decimal (Float32)",double="Decimal (Float64)",ascii="ASCII text",raw="Hex bytes"
 func decode(_ b:[UInt8],_ little:Bool)->String {
 let u=(little ? Array(b.reversed()):b).reduce(UInt64(0)){($0<<8)|UInt64($1)}
 switch self {
 case .unsigned:return String(u)
 case .signed:let shift=64-b.count*8;return String(Int64(bitPattern:u<<shift)>>shift)
 case .float:return String(Float(bitPattern:UInt32(truncatingIfNeeded:u)))
 case .double:return String(Double(bitPattern:u))
 case .ascii:return String(b.map{(32...126).contains($0) ? Character(UnicodeScalar($0)):"·"})
 case .raw:return hex(b)
 }
 }
 func encode(_ s:String,_ n:Int,_ little:Bool)->[UInt8]? {
 let bits=n*8,t=clean(s),v:UInt64
 switch self {
 case .unsigned:guard let x=UInt64(t),bits==64 || x<(UInt64(1)<<bits) else{return nil};v=x
 case .signed:guard let x=Int64(t),bits==64 || (x >= -(Int64(1)<<(bits-1)) && x<(Int64(1)<<(bits-1))) else{return nil};v=UInt64(bitPattern:x)
 case .float:guard n==4,let x=Float(t),x.isFinite else{return nil};v=UInt64(x.bitPattern)
 case .double:guard n==8,let x=Double(t),x.isFinite else{return nil};v=x.bitPattern
 case .ascii:guard s.utf8.count==n,s.utf8.allSatisfy({(32...126).contains($0)}) else{return nil};return Array(s.utf8)
 case .raw:guard let b=parse(s),b.count==n else{return nil};return b
 }
 let a=(0..<n).map{UInt8(truncatingIfNeeded:v>>($0*8))}
 return little ? a:Array(a.reversed())
 }
}
func span(_ a:Int,_ b:Int)->Range<Int> {min(a,b)..<(max(a,b)+1)}
func replaceBytes(_ original:[UInt8],_ r:Range<Int>,_ new:[UInt8])->[UInt8]? {
 guard r.lowerBound>=0,r.upperBound<=original.count,r.count==new.count,(1...8).contains(new.count) else{return nil}
 var copy=original;copy.replaceSubrange(r,with:new);return copy
}
func byteTest(){
 let a:[UInt8]=[9,232,3,8],r=span(2,1)
 precondition(Kind.unsigned.decode(Array(a[r]),true)=="1000")
 let b=Kind.unsigned.encode("1500",2,true)!
 precondition(replaceBytes(a,r,b)==[9,220,5,8] && a[1]==232 && replaceBytes(a,r,[0])==nil)
 precondition(Kind.signed.decode([255],false)=="-1" && Kind.unsigned.encode("256",1,true)==nil)
 precondition(Kind.float.encode("1.5",4,false)==[63,192,0,0] && Kind.double.encode("1",8,false)?.first==63)
 precondition(Kind.ascii.encode("Hi",2,true)==[72,105] && Kind.raw.encode("AB 01",2,false)==[171,1])
 print("PASS reverse selection, 1000 to 1500, safe bounds, signed, float, double, ASCII, hex")
}
struct StudioPane:View {
 @ObservedObject var model:Model
 let file:FileInfo
 @Binding var jump:String
 @State var show=false
 @State var first=0
 @State var last=0
 @State var little=true
 @State var kind=Kind.unsigned
 @State var input=""
 var range:Range<Int> {span(first,last)}
 var formats:[Kind] {Kind.allCases.filter{($0 != .float || range.count==4) && ($0 != .double || range.count==8)}}
 func select(_ x:Int,_ y:Int){
 first=x;last=y;input=""
 if !formats.contains(kind){kind = .unsigned}
 }
 func cell(_ p:CGPoint)->Int {
 let i=max(0,min(15,Int(p.x/29))),j=max(0,min(15,Int(p.y/23)))
 return min(file.bytes.count-1,model.page*256+j*16+i)
 }
 var grid:some View {
 HStack(alignment:.top,spacing:10){
 VStack(spacing:0){ForEach(0..<16,id:\.self){k in
 let start=model.page*256+k*16
 Text(start<file.bytes.count ? addr(start):"").foregroundStyle(.secondary).frame(height:23)
 }}
 VStack(spacing:0){
 ForEach(0..<16,id:\.self){k in
 HStack(spacing:0){
 ForEach(0..<16,id:\.self){col in
 let i=model.page*256+k*16+col
 Text(i<file.bytes.count ? lut[Int(file.bytes[i])]:"").frame(width:29,height:23).foregroundStyle(range.contains(i) ? Color.black:.white).background(range.contains(i) ? mint:.clear)
 }
 }
 }
 }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{g in
 guard file.bytes.indices.contains(model.page*256) else{return}
 select(cell(g.startLocation),cell(g.location))
 })
 }.font(.system(size:13,design:.monospaced))
 }
 var body:some View {
 HStack(alignment:.top,spacing:18){
 ScrollView(.vertical){grid}
 VStack(alignment:.leading,spacing:10){
 Button("Identify fields & find a value…"){show=true}.sheet(isPresented:$show){
 Guide(bytes:file.bytes){p in
 model.page=p.pos/256
 DispatchQueue.main.async {select(p.pos,p.pos+p.n-1);kind=p.k;little=p.le}
 }
 }
 if range.upperBound>file.bytes.count {Text("Select a byte in the grid.")}
 else if range.count>8 {Text("Select up to eight bytes to decode a value.").foregroundStyle(.orange)}
 else {
 let b=Array(file.bytes[range])
 Text("0x"+addr(range.lowerBound)+"  •  \(range.count) bytes").foregroundStyle(mint).monospaced()
 Text(hex(b)).monospaced().textSelection(.enabled)
 if b.count>1 {Picker("",selection:$little){Text("Little endian").tag(true);Text("Big endian").tag(false)}.labelsHidden().pickerStyle(.segmented)}
 ForEach(formats,id:\.self){k in
 Button {kind=k;input=""} label:{
 HStack{Image(systemName:kind==k ? "largecircle.fill.circle":"circle");Text(k.rawValue);Spacer();Text(k.decode(b,little)).monospaced().lineLimit(1).minimumScaleFactor(0.55)}
 }.buttonStyle(.plain).foregroundStyle(kind==k ? mint:.white)
 }
 Divider()
 TextField("New value • "+kind.rawValue,text:$input)
 if let bytes=kind.encode(input,b.count,little) {
 Text("New: "+hex(bytes)).monospaced().foregroundStyle(mint).textSelection(.enabled)
 Button("Save Edited Copy…"){
 if let copy=replaceBytes(file.bytes,range,bytes){model.save(copy,file.url.deletingPathExtension().lastPathComponent+" edited.bin",open:true)}
 }.disabled(bytes==b).buttonStyle(.borderedProminent)
 } else if !input.isEmpty {Text("Value doesn’t fit the selected format and width.").foregroundStyle(.orange)}
 }
 }.frame(maxWidth:.infinity,alignment:.leading)
 }.onChange(of:model.page){_,p in if first/256 != p {select(p*256,p*256)}}
 .onChange(of:jump){_,s in if let x=Int(s,radix:16),file.bytes.indices.contains(x){select(x,x)}}
 .onChange(of:little){_,_ in input=""}
 }
}
