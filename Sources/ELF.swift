import SwiftUI
struct ELFInfo {
 var title="ELF • Incomplete or unsupported header"
 var summary="The file starts with the ELF signature but the header could not be validated. It may be incomplete."
 var platform="",loader="",sections=[String](),libraries=[String](),notes=[String](),valid=false
 var report:String {([title,summary,platform,loader]+notes+libraries.map{"Required library: "+$0}+sections).joined(separator:"\n")}
 init?(_ b:[UInt8]){
 guard b.starts(with:[127,69,76,70]) else{return nil}
 guard b.count>=52,[1,2].contains(b[4]),[1,2].contains(b[5]),b[6]==1 else{return}
 let wide=b[4]==2,le=b[5]==1,w=wide ? 8:4,h=wide ? 64:52
 func num(_ p:Int,_ n:Int)->Int {
 guard p>=0,p<=b.count-n else{return -1}
 var x:UInt64=0
 for i in 0..<n{x=x<<8 | UInt64(b[p+(le ? n-1-i:i)])}
 return Int(exactly:x) ?? -1
 }
 func fits(_ p:Int,_ n:Int)->Bool {p>=0 && n>=0 && p<=b.count-n}
 func string(_ p:Int,_ length:Int)->String{
 guard fits(p,length),let end=b[p..<p+min(length,512)].firstIndex(of:0),end>p else{return ""}
 let bytes=b[p..<end];guard bytes.allSatisfy({$0>=32 && $0<=126}) else{return ""}
 return String(decoding:bytes,as:UTF8.self)
 }
 guard b.count>=h,num(h-12,2)==h,num(20,4)==1 else{return}
 let arch=num(18,2),type=num(16,2)
 let cpu=[3:"Intel x86",8:"MIPS",20:"PowerPC",21:"PowerPC64",22:"IBM S/390",40:"ARM",62:"Intel / AMD x86-64",183:"ARM64",243:"RISC-V",247:"BPF"][arch] ?? "Machine ID \(arch)"
 let ph=num(24+w,w),ps=num(h-10,2),pn=num(h-8,2)
 let sh=num(24+2*w,w),ss=num(h-6,2),sn=num(h-4,2),names=num(h-2,2)
 var dynamic=false
 if pn>0 {
 guard pn<=4096,ps>=(wide ? 56:32),ph>=h,fits(ph,ps*pn) else{notes.append("Missing or unsupported program table.");return}
 for i in 0..<pn {
 let p=ph+i*ps,t=num(p,4),start=num(p+w,w),size=num(p+(wide ? 32:16),w)
 if t==3 {loader=string(start,size)}
 if t==2 {dynamic=true}
 if (t==1 || t==2 || t==3) && !fits(start,size){notes.append("A declared segment extends outside this file.")}
 }
 }
 let kind=[1:"Object file",2:"Executable",3:loader.isEmpty ? "Shared object or position-independent program":"Position-independent program",4:"Core dump"][type] ?? "ELF type \(type)"
 title=kind+" • "+cpu
 summary="\(w*8)-bit • "+(le ? "little endian":"big endian")+" • \(pn) program headers • \(sn) section headers"
 if loader.contains("ld-linux") || loader.contains("ld-musl-"){platform="Likely Linux: the program asks for a Linux loader."}
 else if loader.contains("/system/bin/linker"){platform="Likely Android: the program asks for its system linker."}
 else if b[7]==3 {platform="The file declares the GNU/Linux interface."}
 else if b[7]==9 {platform="The header identifies FreeBSD."}
 else {platform="ELF alone doesn’t identify Linux. The operating system isn’t confirmed by this header."}
 if type==1 {notes.append("A component used when building a program, not normally launched by itself.")}
 if type==4 {notes.append("A snapshot of a process, not an application.")}
 if type==2 || type==3 {notes.append(dynamic ? "Uses dynamic linking information. Library names below are requests, not proof they are installed.":"No dynamic linking segment was found.")}
 valid=true
 guard sn>0 else{notes.append(sh==0 ? "No section table. This can be normal.":"Extended section counts aren’t supported.");return}
 guard sn<=8192,ss>=(wide ? 64:40),sh>=h,fits(sh,ss*sn) else{notes.append("The section table is incomplete or exceeds the preview limit.");return}
 func body(_ i:Int)->(Int,Int)?{
 guard i>=0,i<sn else{return nil}
 let p=sh+i*ss+8+2*w,o=num(p,w),n=num(p+w,w)
 return fits(o,n) ? (o,n):nil
 }
 let labels=body(names)
 let descriptions=[".text":"Compiled instructions",".rodata":"Read-only constants and text",".data":"Initial values for variables",".bss":"Space for variables at runtime",".symtab":"Symbol names for code and data",".dynsym":"Names used by the dynamic linker",".debug_info":"Debugging information",".dynamic":"Linking instructions",".interp":"Program loader name"]
 var sym=false,debug=false,remaining=8192
 for i in 0..<sn{
 let p=sh+i*ss,t=num(p+4,4),idx=num(p,4)
 if t==2 {sym=true}
 if let (o,n)=labels,idx>=0,idx<n {
 let name=string(o+idx,n-idx)
 if name==".debug_info"{debug=true}
 if !name.isEmpty && sections.count<150 {sections.append(name+"   •   "+(descriptions[name] ?? "Section")+"   •   "+String(num(p+8+3*w,w))+" bytes")}
 }
 if t==6,let (start,size)=body(i),let (str,len)=body(num(p+8+4*w,4)){
 for j in 0..<min(remaining,size/(2*w)){
 remaining-=1
 let q=start+j*2*w,tag=num(q,w)
 if tag==0 {break}
 if tag==1 {
 let offset=num(q+w,w)
 if offset>=0,offset<len,libraries.count<128 {
 let lib=string(str+offset,len-offset)
 if !lib.isEmpty && !libraries.contains(lib){libraries.append(lib)}
 }
 }
 }
 }
 }
 notes.append(sym ? "A symbol table is present. Some original names may be available.":"No regular symbol table found. Some original names may be missing.")
 if debug {notes.append("A debugging information section is present.")}
 if sn>151 {notes.append("Showing up to 150 named sections.")}
 if remaining==0 || libraries.count==128 {notes.append("Library preview limit reached.")}
 }
}
struct ELFPage:View {
 let info:ELFInfo
 @ObservedObject var m:Model
 var body:some View{
 ScrollView{
 VStack(alignment:.leading,spacing:15){
 Text(info.title).font(.title.bold()).foregroundStyle(mint)
 Text(info.summary).font(.headline)
 if m.scanning {HStack{ProgressView().controlSize(.small);Text("Decompiling a private copy with Ghidra…")}}
 else if let result=m.analysis {
 let count=result.code.values.filter{$0.contains("{")}.count
 Text("\(result.scan.functions.count) functions indexed • \(count) pseudocode previews in this batch").foregroundStyle(mint)
 if let entry=result.scan.functions.first(where:{["entry","main","_main"].contains($0.name)}){Text(entry.name+": "+entry.meaning)}
 } else if !m.scanError.isEmpty{Text(m.scanError).foregroundStyle(.orange)}
 Text("What can I change?").font(.title3.bold())
 Text("A number in compiled code isn’t necessarily a setting. Choose the program’s JSON or binary plist configuration to edit named values. The executable stays untouched.")
 Button("Choose settings file…"){m.attach()}.buttonStyle(.borderedProminent)
 Text(info.platform)
 if !info.loader.isEmpty {Text("Requested loader: "+info.loader).monospaced()}
 ForEach(info.notes.indices,id:\.self){i in Text(info.notes[i]).foregroundStyle(.secondary)}
 HStack{
 Button("View functions & pseudocode"){m.tab=5}.buttonStyle(.borderedProminent).disabled(!info.valid)
 Button("View readable text"){m.tab=1}
 }
 Divider()
 Text("Required libraries").font(.title3.bold())
 Text(info.libraries.isEmpty ? "No library names recovered from the section table.":info.libraries.joined(separator:"   •   "))
 Text("File structure").font(.title3.bold())
 ForEach(info.sections.indices,id:\.self){i in Text(info.sections[i]).font(.body.monospaced())}
 }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
 }
 }
}
func elfTests(_ dir:URL)throws{
 func get(_ s:String)throws->[UInt8]{Array(try Data(contentsOf:dir.appendingPathComponent(s)))}
 let a=try get("sample.elf"),c=try get("client.elf"),l=try get("libsample.so")
 let first=ELFInfo(a)!,second=ELFInfo(c)!
 precondition(first.title.contains("ARM64") && first.sections.contains{$0.contains(".text")} && first.summary.contains("64-bit"))
 precondition(second.summary.contains("32-bit") && second.platform.contains("Likely Linux") && second.libraries==["libsample.so"])
 precondition(ELFInfo(l)!.title.contains("Shared") && ELFInfo([0])==nil)
 for i in 4..<64{precondition(ELFInfo(Array(a.prefix(i)))?.valid==false)}
 var fake=Array(repeating:UInt8(0),count:52)
 fake.replaceSubrange(0..<7,with:[127,69,76,70,1,2,1]);fake[17]=1;fake[19]=20;fake[23]=1;fake[41]=52
 precondition(ELFInfo(fake)!.summary.contains("big endian"))
 print(first.title,second.title,"PASS ELF fixtures, library, loader, truncation and byte order")
}
