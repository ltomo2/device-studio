import SwiftUI
import CryptoKit
struct Area {
 let name:String,start:Int,size:Int,kind:UInt8,sub:UInt8
 var purpose:String {
 if kind==0 {return "Space for a device program"}
 if kind==1 {switch sub {
 case 0:return "Tracks which program to start after an update"
 case 2:return "Small settings kept when power is off"
 case 3:return "Reserved for crash reports"
 case 130:return "Storage for files"
 default:break}}
 return "Reserved device storage"
 }
 func coverage(_ n:Int)->String {n<=start ? "Not included":n>=start+size ? "Included":"Partly included"}
}
struct Firmware {
 let areas:[Area],title:String,details:String,checks:[String],clues:[String],tableOK:Bool
 var report:String {
 ([title,details]+clues+checks+areas.map{$0.name+" — "+$0.purpose+" • "+$0.coverage(length)}).joined(separator:"\n")
 }
 let length:Int
 init?(_ a:FileInfo){
 let b=a.bytes
 guard b.count>=0x9000,b[0]==233,b[1]>0,b[1]<=16,b[12]==9,b[13]==0 else{return nil}
 func word(_ p:Int)->Int {Int(b[p]) | Int(b[p+1])<<8 | Int(b[p+2])<<16 | Int(b[p+3])<<24}
 var list=[Area](),ok=false
 for p in stride(from:0x8000,to:0x9000,by:32){
 if b[p]==235 && b[p+1]==235 {
 ok=Array(Insecure.MD5.hash(data:Data(b[0x8000..<p])))==Array(b[p+16..<p+32]);break
 }
 guard b[p]==170,b[p+1]==80 else{break}
 let n=b[p+12..<p+28].prefix{$0>=32 && $0<127}
 let area=Area(name:String(decoding:n,as:UTF8.self),start:word(p+4),size:word(p+8),kind:b[p+2],sub:b[p+3])
 guard area.start>=0x9000,area.size>0 else{return nil}
 list.append(area)
 }
 guard let end=list.map({$0.start+$0.size}).max(),list.contains(where:{$0.kind==0}) else{return nil}
 areas=list;tableOK=ok;length=b.count
 title="ESP32-S3 • Software for an embedded device"
 var check=[ok ? "Storage map: its saved check value matches.":"Storage map: check missing or mismatched. Treat this layout as tentative."]
 var hints=[String]()
 func inspect(_ start:Int,_ size:Int,_ label:String)->Range<Int>? {
 let stop=min(b.count,start+size)
 guard start+24<=stop,b[start]==233,b[start+1]>0,b[start+1]<=16,b[start+12]==9,b[start+13]==0 else {check.append(label+": no complete matching header found.");return nil}
 var p=start+24,x:UInt8=239
 for _ in 0..<Int(b[start+1]){
 guard p+8<=stop else {check.append(label+": incomplete section header.");return nil}
 let n=word(p+4);p+=8
 guard n<=stop-p else {check.append(label+": a section extends beyond the available bytes.");return nil}
 for byte in b[p..<p+n]{x ^= byte};p+=n
 }
 let q=start+((p-start)/16+1)*16
 guard q<=stop else {check.append(label+": missing check byte.");return nil}
 let match=x==b[q-1]
 guard b[start+23]==1,q+32<=stop else {check.append(label+": no complete SHA-256 check available.");return nil}
 let good=Array(SHA256.hash(data:Data(b[start..<q])))==Array(b[q..<q+32])
 check.append(label+(match && good ? ": complete image. Both the checksum and SHA-256 match.":": integrity check failed."))
 return match && good ? start..<q+32:nil
 }
 _=inspect(0,0x8000,"Startup program")
 var ends=false
 for area in list where area.kind==0 && area.start<b.count {
 guard let span=inspect(area.start,area.size,"Device program ("+area.name+")") else{continue}
 ends = ends || span.upperBound==b.count
 let d=Data(b[span])
 func has(_ s:String)->Bool {d.range(of:Data(s.utf8)) != nil}
 if let t=d.range(of:Data("<title>".utf8)),let z=d.range(of:Data("</title>".utf8),in:t.upperBound..<d.endIndex),z.lowerBound-t.upperBound<100 {
 let name=String(decoding:d[t.upperBound..<z.lowerBound],as:UTF8.self)
 if name.allSatisfy({$0.isLetter || $0.isNumber || " -_.".contains($0)}) && !name.isEmpty {hints.append("The program contains a web page titled “"+name+"”. This suggests a dashboard you could view in a browser.")}
 }
 if has("wifi_init") || has("WiFi"){hints.append("Wi-Fi software is present. This doesn’t tell us whether the device connects to a network or creates one.")}
 if has("WebSocket") || has("websocket"){hints.append("WebSocket text suggests the page may exchange live updates with the device.")}
 if has("arduino-lib-builder"){hints.append("Build information points to Arduino tools. It doesn’t identify the exact board.")}
 }
 details="This looks like firmware, the software a small electronic device uses when it powers on. The startup program loads the main program. "+(b.count<end ? "The storage map extends to "+String(end)+" bytes, but this file contains "+String(b.count)+"."+(ends ? " It ends exactly after a checked program. That program is complete even though the whole storage area isn’t here.":" Some mapped storage is absent."):"The file covers the mapped storage.")
 checks=check;clues=hints
 }
}
struct FirmwarePage:View {
 let fw:Firmware
 var body:some View {
 ScrollView {
 VStack(alignment:.leading,spacing:13){
 Text(fw.title).font(.title2.bold()).foregroundStyle(mint)
 Text(fw.details).lineSpacing(4)
 Text("What might it do?").font(.headline)
 ForEach(fw.clues.indices,id:\.self){i in Text(fw.clues[i])}
 Text("These are clues from stored data, not observed behaviour. The device’s exact job is still unknown.").foregroundStyle(.secondary)
 Divider()
 Text("Is anything missing?").font(.headline)
 ForEach(fw.checks.indices,id:\.self){i in Text(fw.checks[i])}
 Text("Matching checks help detect damage. They don’t prove who made the file or that it’s safe.").foregroundStyle(.secondary)
 Text("Storage map").font(.headline)
 ForEach(fw.areas.indices,id:\.self){i in
 let area=fw.areas[i]
 HStack{Text(area.name).monospaced().frame(width:105,alignment:.leading);Text(area.purpose);Spacer();Text(area.coverage(fw.length)).foregroundStyle(area.coverage(fw.length)=="Included" ? mint:Color.orange)}
 }
 Text("“Partly included” refers to the space reserved, not necessarily the program itself. A second program slot allows updates. Its absence here doesn’t mean it’s empty on the device.").foregroundStyle(.secondary)
 }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
 }
 }
}
