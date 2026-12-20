using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
namespace DeviceStudio.Windows;

public partial class MainWindow
{
    // Opt-in, local fixtures only. No shell, network requests or user files.
    private async void RunChecks(object? sender, EventArgs e)
    {
        ContentRendered-=RunChecks;
        var results=new List<string>();
        var temp=Directory.CreateTempSubdirectory("StudioChecks-");
        void Check(bool ok,string name){
            if(!ok) throw new InvalidOperationException(name);
            results.Add("PASS "+name);
        }
        void Render(string name)
        {
            UpdateLayout();
            var content=(FrameworkElement)Content;
            var bitmap=new RenderTargetBitmap((int)content.ActualWidth,(int)content.ActualHeight,96,96,PixelFormats.Pbgra32);
            bitmap.Render(content);
            var png=new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(bitmap));
            using var f=File.OpenWrite(Path.Combine(temp.FullName,name+".png"));
            png.Save(f);
        }
        int rc=1;
        try{
            using var icon=System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
            Check(icon!=null && Icon!=null && ((BitmapSource)FindResource("Logo")).PixelWidth==256,"Windows executable, window and brand icon");
            Render("Files");
            var x=Path.Combine(temp.FullName,"Sample A.bin");
            var y=Path.Combine(temp.FullName,"Sample B.bin");
            WriteNew(x,"123456789"u8.ToArray());WriteNew(y,"123446789AB"u8.ToArray());
            await LoadAsync([x]);
            Check(checks.Length==3 && checks[2]=="CBF43926" && printable.Contains("123456789"),"File inspection, strings and CRC32");
            Expected.Text=checks[0].ToLowerInvariant();Check(Verdict.Text=="Match","SHA-256 verify");
            await LoadAsync([y],true);
            Check(DiffText.Text.Contains("3 differing") && DiffText.Text.Contains("2 regions"),"Offset comparison and trailing bytes");
            try{WriteNew(x,[]);throw new Exception("Overwrite allowed");}catch(IOException){}
            Check(File.ReadAllText(x)=="123456789","Original file preserved");
            OffsetBox.Text="0x02";Jump_Click(this,new RoutedEventArgs());Check(NewByte.Text=="33","Byte navigation");
            MainTabs.SelectedIndex=1;
            NumberInput.Clear();ConvertBytes(false);Check(NumberInput.Text=="1000","Little-endian decoding");
            NumberInput.Text="1500";ConvertBytes(true);Check(HexInput.Text=="DC 05","Number encoding");
            ConverterInput.Text="Studio ✓";Encode_Click(this,new RoutedEventArgs());ConverterInput.Clear();Decode_Click(this,new RoutedEventArgs());
            Check(ConverterInput.Text=="Studio ✓","UTF-8 Base64 round trip");
            var script=Path.Combine(temp.FullName,"Notes.sh");WriteNew(script,"# example\n"u8.ToArray());OpenScript(script);
            Check(MainTabs.SelectedIndex==2 && ScriptEditor.Text.StartsWith("# example"),"Open script as text");
            MainTabs.SelectedIndex=3;SwitchPage(0);HostBox.Text="example.invalid";
            Autofill_Click(this,new RoutedEventArgs());
            Check(HostBox.Text=="example.invalid","Local auto-fill preserves device address");
            LocalIp.Text="Test interface";SessionStatus.Text="Offline preview";connected=true;
            _allItems.Add(new(false,"notes.json"));_allItems.Add(new(true,"Project files"));_allItems.Add(new(false,"summary.txt"));
            FilterBox.Text="NOTES";Check(_visibleItems.Count==1,"Case-independent search");
            FilterBox.Clear();Check(_visibleItems.Count==3&&_visibleItems[0].IsDirectory,"Folder-first listing");
            RemoteList.SelectedIndex=1;
            SetProgress("Sample transfer",1536,3072);Check(TransferProgress.Value==50,"Determinate progress");
            Render("Browser");
            Width=MinWidth;Height=MinHeight;
            ViewMode(true);Render("Grid");
            Check(Heading.Visibility==Visibility.Collapsed && RemoteList.ActualWidth>460 && RemoteList.ActualHeight>80,"Minimum size grid");
            connected=false;UpdateControls();ViewMode(false);SwitchPage(2);UpdateLayout();
            Check(TerminalPage.IsVisible && !BrowserPage.IsVisible && !SendBtn.IsEnabled,"Disconnected terminal controls");
            SwitchPage(1);UpdateLayout();Check(UploadPage.IsVisible && !UploadBtn.IsEnabled,"Disconnected upload controls");
            SwitchPage(3);UpdateLayout();Check(HistoryPage.IsVisible && HistoryList.Items.Count>0,"History");
            var changes=new Samples();
            using var input=new MemoryStream(Encoding.ASCII.GetBytes("3\r\nabc\r\n4\r\ndefg\r\n0\r\n\r\n"));
            using var output=new MemoryStream();
            long length=await HttpWire.CopyChunkedAsync(input,output,changes,CancellationToken.None);
            Check(length==7 && Encoding.ASCII.GetString(output.ToArray())=="abcdefg" && changes.Values.SequenceEqual(new long[]{3,7}),"Cumulative chunk progress");
            var archive=Path.Combine(temp.FullName,"archive.tar.gz");
            using(var file=File.Create(archive))
            using(var gz=new System.IO.Compression.GZipStream(file,System.IO.Compression.CompressionMode.Compress))
            using(var tar=new System.Formats.Tar.TarWriter(gz))tar.WriteEntry(x,"folder/sample.bin");
            var dir=Path.Combine(temp.FullName,"saved");
            await ExtractTarGzSafeAsync(archive,dir);
            Check(File.ReadAllText(Path.Combine(dir,"folder","sample.bin"))=="123456789","Nested archive round trip");
            rc=0;
        }catch(Exception ex){results.Add("FAIL "+ex);}
        finally{
            File.WriteAllLines(Path.Combine(temp.FullName,"checks.txt"),results);
            System.Windows.Application.Current.Shutdown(rc);
        }
    }
    private sealed class Samples:IProgress<TransferUpdate>
    {
        internal readonly List<long> Values=[];
        public void Report(TransferUpdate u)=>Values.Add(u.Bytes);
    }
}
