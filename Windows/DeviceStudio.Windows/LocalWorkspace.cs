using System.IO;
using System.Text;
using System.Security.Cryptography;
using System.Globalization;
using System.Windows;
using MessageBox = System.Windows.MessageBox;
using Key = System.Windows.Input.Key;

namespace DeviceStudio.Windows;

public partial class MainWindow
{
    private byte[] original = [];
    private string report = "", printable = "", scriptSaved = "";
    private string[] checks = [];
    private bool loading;
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private static readonly uint[] CrcTable = Enumerable.Range(0,256).Select(i => {
        uint v = (uint)i;
        for (int j=0;j<8;j++) v=(v>>1)^((v&1)==0 ? 0u : 0xedb88320u);
        return v;
    }).ToArray();

    private static void Error(Exception ex) => MessageBox.Show(ex.Message, "Device Studio", MessageBoxButton.OK, MessageBoxImage.Warning);
    private void Shortcuts(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (System.Windows.Input.Keyboard.Modifiers != System.Windows.Input.ModifierKeys.Control) return;
        if (e.Key == Key.O) FileOpen_Click(this,e);
        else if (e.Key == Key.S && MainTabs.SelectedIndex==2) ScriptSave_Click(this,e);
        else return;
        e.Handled=true;
    }
    private void FilesOver(object sender,System.Windows.DragEventArgs e)
    {
        e.Effects=e.Data.GetData(System.Windows.DataFormats.FileDrop) is string[] {Length:1 or 2}
            ? System.Windows.DragDropEffects.Copy : System.Windows.DragDropEffects.None;
        e.Handled=true;
    }
    private async void FilesDropped(object sender,System.Windows.DragEventArgs e)
    {
        if(e.Data.GetData(System.Windows.DataFormats.FileDrop) is string[] paths) await LoadAsync(paths);
    }
    private async void FileOpen_Click(object sender,RoutedEventArgs e) => await Pick(false);
    private async void Compare_Click(object sender,RoutedEventArgs e) => await Pick(true);
    private async Task Pick(bool compare)
    {
        var picker=new Microsoft.Win32.OpenFileDialog {Multiselect=!compare || checks.Length==0,
            Title=compare ? (checks.Length>0 ? "Compare the open file with…" : "Choose two files") : "Inspect one file or compare two"};
        if(picker.ShowDialog(this)!=true) return;
        if(compare && checks.Length==0 && picker.FileNames.Length!=2) {Error(new Exception("Select two files to compare."));return;}
        await LoadAsync(picker.FileNames,compare && checks.Length>0);
    }
    private static byte[] ReadLimited(string name, int limit=128*1024*1024)
    {
        using var file=File.OpenRead(name);
        if(file.Length>limit) throw new IOException($"Choose a file up to {limit/1048576} MiB.");
        byte[] data=new byte[(int)file.Length];file.ReadExactly(data);return data;
    }
    private static string Crc(byte[] data)
    {
        uint crc=uint.MaxValue;
        foreach(byte b in data) crc=CrcTable[(crc^b)&255]^(crc>>8);
        return (~crc).ToString("X8");
    }
    private static string Strings(byte[] data)
    {
        var s=new StringBuilder(); int start=0;
        for(int i=0;i<=data.Length;i++){
            if(i<data.Length && data[i] is >=32 and <=126) continue;
            if(i-start>=4) s.AppendLine($"{start:X8}    "+Encoding.ASCII.GetString(data,start,Math.Min(i-start,1024)));
            if(s.Length>1_000_000){s.AppendLine("Preview limit reached.");break;}
            start=i+1;
        }
        return s.ToString();
    }
    private static string CompareFiles(byte[] a,byte[] b)
    {
        int changes=0,ranges=0,start=-1,n=Math.Max(a.Length,b.Length);
        var lines=new StringBuilder();
        for(int i=0;i<=n;i++){
            if(i<n && (i>=a.Length || i>=b.Length || a[i]!=b[i])){
                if(start<0) start=i;
                changes++;
            } else if(start>=0){
                if(++ranges<=10000) lines.AppendLine($"0x{start:X8} – 0x{i-1:X8}    {i-start:N0} bytes");
                start=-1;
            }
        }
        return changes==0 ? "Identical • every byte matches" :
            $"{changes:N0} differing bytes • {ranges:N0} regions • {1-(double)changes/n:P4} match\nCompared at matching offsets."+
            (ranges>10000?" First 10,000 regions shown.":"")+"\n\n"+lines;
    }
    private string openedName="";
    private async Task LoadAsync(string[] paths,bool reuse=false)
    {
        if(loading) return;
        loading=true;
        try {
            if(paths.Length is <1 or >2) throw new IOException("Choose one or two files.");
            if(!reuse && paths.Length==1 && Path.GetExtension(paths[0]).ToLowerInvariant() is ".sh" or ".bash" or ".zsh"){
                OpenScript(paths[0]);return;
            }
            var title=reuse ? openedName : Path.GetFileName(paths[0]);
            var second=reuse || paths.Length==2 ? paths[^1] : null;
            System.Windows.Input.Mouse.OverrideCursor=System.Windows.Input.Cursors.Wait;
            var info=await Task.Run(()=>{
                var a=reuse ? original : ReadLimited(paths[0]);
                var b=second==null?null:ReadLimited(second);
                string[] hashes=[Convert.ToHexString(SHA256.HashData(a)),Convert.ToHexString(MD5.HashData(a)),Crc(a)];
                string facts=$"{a.Length:N0} bytes    •    Header  {Convert.ToHexString(a.AsSpan(0,Math.Min(12,a.Length)))}\nSHA-256  {hashes[0]}\nMD5      {hashes[1]}    CRC32  {hashes[2]}";
                if(b!=null) facts+=$"\nCompared with {Path.GetFileName(second)}  •  {b.Length:N0} bytes\nSHA-256  {Convert.ToHexString(SHA256.HashData(b))}";
                string preview;
                try {preview=Utf8.GetString(a,0,Math.Min(65536,a.Length));if(preview.Contains('\0')) preview=HexPreview(a);}
                catch(DecoderFallbackException){preview=HexPreview(a);}
                return (a,hashes,facts,preview,strings:Strings(a),diff:b==null?"":CompareFiles(a,b));
            });
            original=info.a;openedName=title;checks=info.hashes;
            FileTitle.Text=second==null?title:title+"  vs  "+Path.GetFileName(second);
            FileFacts.Text=info.facts;FilePreview.Text=info.preview;DiffText.Text=info.diff;
            report=FileTitle.Text+"\n"+info.facts+"\n\n"+info.diff;
            printable=info.strings;StringSearch.Clear();StringsBox.Text=printable;
            OffsetBox.Text="0";NewByte.Clear();ByteText.Text=HexPreview(original);
            Expected.Clear();Verdict.Text="";Landing.Visibility=Visibility.Collapsed;Inspection.Visibility=Visibility.Visible;
            DiffTab.Visibility=second==null?Visibility.Collapsed:Visibility.Visible;
            MainTabs.SelectedIndex=0;Details.SelectedIndex=second==null?0:3;
        } catch(Exception ex){Error(ex);}
        finally {loading=false;System.Windows.Input.Mouse.OverrideCursor=null;}
    }
    private void VerifyHash(object sender,System.Windows.Controls.TextChangedEventArgs e)
    {
        if(Verdict==null) return;
        var value=Expected.Text.Trim();
        Verdict.Text=value.Length==0?"":checks.Contains(value,StringComparer.OrdinalIgnoreCase)?"Match":"No match";
    }
    private void SearchStrings(object sender,System.Windows.Controls.TextChangedEventArgs e)
    {
        if(StringsBox!=null) StringsBox.Text=StringSearch.Text==""?printable:string.Join("\n",printable.Split('\n').Where(s=>s.Contains(StringSearch.Text,StringComparison.OrdinalIgnoreCase)));
    }
    private static void WriteNew(string path,byte[] data)
    {
        using var f=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None);
        f.Write(data);
    }
    private bool Save(string name,byte[] bytes)
    {
        var p=new Microsoft.Win32.SaveFileDialog{FileName=name,Title="Save a new copy • existing files are protected",OverwritePrompt=false};
        if(p.ShowDialog(this)!=true)return false;
        try {WriteNew(p.FileName,bytes);return true;}catch(Exception ex){Error(ex);return false;}
    }
    private void Export_Click(object sender,RoutedEventArgs e)=>Save("Device Studio report.txt",Utf8.GetBytes(report));
    private int Offset()
    {
        var s=OffsetBox.Text.Trim();
        int p=s.StartsWith("0x",StringComparison.OrdinalIgnoreCase)?Convert.ToInt32(s[2..],16):int.Parse(s);
        if(p<0 || p>=original.Length)throw new IOException("Offset is outside this file.");
        return p;
    }
    private void Jump_Click(object sender,RoutedEventArgs e)
    {
        try {int p=Offset();ByteText.Text=HexPreview(original,p);ByteText.ScrollToHome();NewByte.Text=original[p].ToString("X2");}
        catch(Exception ex){Error(ex);}
    }
    private void Patch_Click(object sender,RoutedEventArgs e)
    {
        try {
            if(NewByte.Text.Length!=2 || !byte.TryParse(NewByte.Text,NumberStyles.AllowHexSpecifier,null,out var value)) throw new FormatException("Enter two hex digits.");
            int p=Offset();var copy=original.ToArray();copy[p]=value;Save("edited-"+openedName,copy);
        }catch(Exception ex){Error(ex);}
    }
    private bool MayDiscard()=>ScriptEditor.Text==scriptSaved || MessageBox.Show(this,"Discard unsaved script edits?","Device Studio",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes;
    private void ClosingWindow(object? sender,System.ComponentModel.CancelEventArgs e){e.Cancel=!MayDiscard();}
    private void OpenScript(string path)
    {
        if(!MayDiscard())return;
        ScriptEditor.Text=Utf8.GetString(ReadLimited(path,1048576)).TrimStart('\uFEFF');
        scriptSaved=ScriptEditor.Text;ScriptName.Text=Path.GetFileName(path);MainTabs.SelectedIndex=2;
    }
    private void ScriptOpen_Click(object sender,RoutedEventArgs e)
    {
        var p=new Microsoft.Win32.OpenFileDialog{Filter="Shell scripts|*.sh;*.bash;*.zsh"};
        if(p.ShowDialog(this)==true)try{OpenScript(p.FileName);}catch(Exception ex){Error(ex);}
    }
    private void ScriptSave_Click(object sender,RoutedEventArgs e)
    {
        if(Save("copy-"+ScriptName.Text,Utf8.GetBytes(ScriptEditor.Text.ReplaceLineEndings("\n"))))scriptSaved=ScriptEditor.Text;
    }
    private void Decode_Click(object sender,RoutedEventArgs e)
    {
        try {ConverterInput.Text=Utf8.GetString(Convert.FromBase64String(ConverterOutput.Text));} catch(Exception ex){Error(ex);}
    }
    private void ReadNumber_Click(object sender,RoutedEventArgs e)=>ConvertBytes(false);
    private void WriteNumber_Click(object sender,RoutedEventArgs e)=>ConvertBytes(true);
    private void ConvertBytes(bool write)
    {
        try {
            var bytes=Convert.FromHexString(HexInput.Text.Replace(" ",""));
            int n=bytes.Length,k=NumberKind.SelectedIndex;
            if(n is not (1 or 2 or 4 or 8) || k==2 && n!=4 || k==3 && n!=8)throw new FormatException("Use 1, 2, 4 or 8 bytes. Float needs 4; double needs 8.");
            bool reverse=Little.IsChecked!=true;
            if(reverse)Array.Reverse(bytes);
            if(!write){
                NumberInput.Text=k switch {
                    2=>BitConverter.ToSingle(bytes).ToString("R"),
                    3=>BitConverter.ToDouble(bytes).ToString("R"),
                    _=>new System.Numerics.BigInteger(bytes,isUnsigned:k==0).ToString()
                };return;
            }
            var s=NumberInput.Text;
            if(k==2)bytes=BitConverter.GetBytes(float.Parse(s));
            else if(k==3)bytes=BitConverter.GetBytes(double.Parse(s));
            else {
                var v=System.Numerics.BigInteger.Parse(s);
                Array.Fill(bytes,v.Sign<0?(byte)255:(byte)0);
                if(!v.TryWriteBytes(bytes,out _,isUnsigned:k==0))throw new OverflowException("Number does not fit this width.");
            }
            if(reverse)Array.Reverse(bytes);
            HexInput.Text=string.Join(" ",bytes.Select(b=>b.ToString("X2")));
        } catch(Exception ex){Error(ex);}
    }
}
