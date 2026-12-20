using System.IO;
using System.Net;
using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;
using Button = System.Windows.Controls.Button;
using RadioButton = System.Windows.Controls.RadioButton;
using Brushes = System.Windows.Media.Brushes;
using MessageBox = System.Windows.MessageBox;
namespace DeviceStudio.Windows;

public partial class MainWindow
{
    private string currentFolder="/tmp";
    private bool busy, connected;
    private int revision;
    private void Section_Click(object sender,RoutedEventArgs e)
    {
        int i=int.Parse((string)((Button)sender).Tag);
        if(i==0){HostBox.Focus();return;}
        SwitchPage(i-1);
    }
    private void PageChanged(object sender,RoutedEventArgs e)=>SwitchPage(int.Parse((string)((RadioButton)sender).Tag));
    private void SwitchPage(int page)
    {
        FrameworkElement[] pages=[BrowserPage,UploadPage,TerminalPage,HistoryPage];
        RadioButton[] nav=[Nav0,Nav1,Nav2];
        Button[] tabs=[Link1,Link2,Link3,Link4];
        for(int i=0;i<pages.Length;i++){
            pages[i].Visibility=i==page?Visibility.Visible:Visibility.Collapsed;
            tabs[i].Background=i==page?(System.Windows.Media.Brush)FindResource("Lilac"):Brushes.Transparent;
            if(i<nav.Length) nav[i].IsChecked=i==page;
        }
    }
    private void Rows_Click(object sender,RoutedEventArgs e)=>ViewMode(false);
    private void Tiles_Click(object sender,RoutedEventArgs e)=>ViewMode(true);
    private void ViewMode(bool tiles)
    {
        RemoteList.ItemsPanel=(ItemsPanelTemplate)FindResource(tiles?"Tiles":"Rows");
        RemoteList.ItemTemplate=(DataTemplate)FindResource(tiles?"FileTile":"FileRow");
        Heading.Visibility=tiles?Visibility.Collapsed:Visibility.Visible;
        GridButton.Background=tiles?(System.Windows.Media.Brush)FindResource("Lilac"):Brushes.Transparent;
        ListButton.Background=!tiles?(System.Windows.Media.Brush)FindResource("Lilac"):Brushes.Transparent;
    }
    private void UpdateControls()
    {
        bool ready=connected&&!busy;
        HostBox.IsReadOnly=PortBox.IsReadOnly=connected||busy;
        ConnectBtn.Visibility=connected?Visibility.Collapsed:Visibility.Visible;
        ConnectBtn.IsEnabled=!busy;
        DisconnectBtn.Visibility=connected?Visibility.Visible:Visibility.Collapsed;
        DisconnectBtn.IsEnabled=!busy;
        UploadBtn.IsEnabled=RefreshBtn.IsEnabled=SendBtn.IsEnabled=RemoteList.IsEnabled=ready;
        RemotePathBox.IsReadOnly=busy;
        Prev.IsEnabled=ready&&_back.Count>0;Next.IsEnabled=ready&&_forward.Count>0;
        Up.IsEnabled=ready&&currentFolder!="/";
        SessionStatus.Foreground=(System.Windows.Media.Brush)FindResource(connected?"Mint":"Muted");
        ItemCount.Text=!connected?"Enter the device address above and select Connect.":$"{_visibleItems.Count} of {_allItems.Count} items   •   {currentFolder}";
        EmptyFolder.Visibility=_visibleItems.Count==0?Visibility.Visible:Visibility.Collapsed;
        EmptyHint.Text=!connected?"Connect to browse device files":busy?"Working…":FilterBox.Text.Length>0?"No matching items":"This folder is empty";
        SearchHint.Visibility=FilterBox.Text.Length>0?Visibility.Collapsed:Visibility.Visible;
    }
    private void Lock(bool value){busy=value;UpdateControls();}
    private async Task Go(string target,int direction=0)
    {
        if(!connected||busy)return;
        string old=currentFolder;
        Lock(true);
        try{
            await NavigateAsync(target,direction==0);
            currentFolder=RemotePathBox.Text;
            if(direction<0){_back.Pop();_forward.Push(old);}
            if(direction>0){_forward.Pop();_back.Push(old);}
            if(old!=currentFolder)FilterBox.Clear();
        }catch(Exception ex){
            RemotePathBox.Text=old;AppendTerminal(ex.Message);AddHistory(ex.Message);Error(ex);
        }finally{Lock(false);}
    }
    private async void Back_Click(object sender,RoutedEventArgs e){if(_back.TryPeek(out var p))await Go(p,-1);}
    private async void Forward_Click(object sender,RoutedEventArgs e){if(_forward.TryPeek(out var p))await Go(p,1);}
    private async void Parent_Click(object sender,RoutedEventArgs e)=>await Go(JoinRemote(currentFolder,".."));
    private async void Refresh_Click(object sender,RoutedEventArgs e)=>await Go(RemotePathBox.Text);
    private async void RemotePathBox_KeyDown(object sender,System.Windows.Input.KeyEventArgs e)
    {
        if(e.Key==Key.Enter){e.Handled=true;await Go(RemotePathBox.Text);}
    }
    private async void RemoteList_DoubleClick(object sender,MouseButtonEventArgs e)
    {
        if(e.OriginalSource is DependencyObject o && ItemsControl.ContainerFromElement(RemoteList,o) is ListBoxItem {DataContext: BrowserItem item} && item.IsDirectory)
            await Go(JoinRemote(currentFolder,item.Name));
    }
    private async void Item_Click(object sender,RoutedEventArgs e)
    {
        if(((Button)sender).DataContext is not BrowserItem item || busy || !connected)return;
        RemoteList.SelectedItem=item;RemotePathBox.Text=currentFolder;
        if(item.IsDirectory)await Go(JoinRemote(currentFolder,item.Name));
        else {SwitchPage(2);Preview_Click(sender,e);}
    }
    private void RowDownload_Click(object sender,RoutedEventArgs e)
    {
        if(busy || !connected)return;
        RemoteList.SelectedItem=((Button)sender).DataContext;RemotePathBox.Text=currentFolder;
        Download_Click(sender,e);
    }
    private void Autofill_Click(object sender,RoutedEventArgs e)
    {
        try {LocalIp.Text=GetLanAddress()?.ToString()??"Not detected";}catch(Exception ex){Error(ex);}
    }
    private IPAddress LocalAddress()
    {
        Autofill_Click(this,new RoutedEventArgs());
        return IPAddress.TryParse(LocalIp.Text,out var ip)?ip:throw new IOException("No local IPv4 address found.");
    }
    private CancellationTokenSource? transfer;
    private CancellationToken BeginTransfer()
    {
        transfer=new CancellationTokenSource();
        StopBtn.Visibility=Visibility.Visible;
        return transfer.Token;
    }
    private void Stop_Click(object sender,RoutedEventArgs e)
    {
        transfer?.Cancel();
    }
    private async Task Stopped()
    {
        await DisconnectAsync();
        SetProgress("Stopped",0,0);
        AddHistory("Stopped locally and disconnected. Check the device for any running work.");
    }
    private IProgress<TransferUpdate> Track(string label)
    {
        int id=++revision;
        return new Progress<TransferUpdate>(p=>{if(id==revision) SetProgress(label,p.Bytes,p.Total);});
    }
    private void EndTransfer(){StopBtn.Visibility=Visibility.Collapsed;transfer?.Dispose();transfer=null;revision++;TransferProgress.IsIndeterminate=false;Lock(false);}
}
