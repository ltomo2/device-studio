using Microsoft.Win32;
using OpenFileDialog = Microsoft.Win32.OpenFileDialog;
using SaveFileDialog = Microsoft.Win32.SaveFileDialog;
using MessageBox = System.Windows.MessageBox;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.Formats.Tar;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Net.NetworkInformation;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Forms = System.Windows.Forms;

namespace DeviceStudio.Windows;

public partial class MainWindow : Window
{
    private readonly ObservableCollection<BrowserItem> _allItems = new();
    private readonly ObservableCollection<BrowserItem> _visibleItems = new();
    private readonly Stack<string> _back = new();
    private readonly Stack<string> _forward = new();
    private ShellSession? _session;

    public MainWindow()
    {
        InitializeComponent();
        RemoteList.ItemsSource = _visibleItems;
        HistoryList.ItemsSource = new ObservableCollection<HistoryEntry>();
        SwitchPage(0);ViewMode(false);UpdateControls();
        if(Environment.GetCommandLineArgs().Skip(1).SequenceEqual(new[]{"--self-test"})) ContentRendered+=RunChecks;
        Width=Math.Min(Width,SystemParameters.WorkArea.Width);
        Height=Math.Min(Height,SystemParameters.WorkArea.Height);
        AddHistory("Ready — select a local file or connect a device shell.");
    }

    private void AddHistory(string text) => ((ObservableCollection<HistoryEntry>)HistoryList.ItemsSource).Insert(0, new HistoryEntry(DateTime.Now, text));
    private void SetProgress(string status, long received, long? total = null)
    {
        TransferStatus.Text = status;
        TransferBytes.Text = total is > 0 ? $"{FormatBytes(received)} / {FormatBytes(total.Value)}" : FormatBytes(received);
        TransferProgress.IsIndeterminate = total is null;
        TransferProgress.Value = total is > 0 ? Math.Min(100, received * 100d / total.Value) : 0;
    }

    private static string FormatBytes(long value)
    {
        string[] units = ["bytes", "KB", "MB", "GB", "TB"];
        double n = Math.Max(0, value); int i = 0;
        while (n >= 1024 && i < units.Length - 1) { n /= 1024; i++; }
        return i == 0 ? $"{n:0} {units[i]}" : $"{n:0.0} {units[i]}";
    }

    private static string HexPreview(byte[] bytes, int first=0)
    {
        var sb = new StringBuilder();
        for (int offset = first; offset < Math.Min(bytes.Length, first+32_768); offset += 16)
        {
            sb.Append($"{offset:X8}  ");
            for (int i = 0; i < 16; i++) sb.Append(offset + i < bytes.Length ? $"{bytes[offset + i]:X2} " : "   ");
            sb.Append(" ");
            for (int i = 0; i < 16 && offset + i < bytes.Length; i++) sb.Append(bytes[offset + i] is >= 32 and <= 126 ? (char)bytes[offset + i] : '.');
            sb.AppendLine();
        }
        return sb.ToString();
    }

    private void Encode_Click(object sender, RoutedEventArgs e) => ConverterOutput.Text = Convert.ToBase64String(Encoding.UTF8.GetBytes(ConverterInput.Text));
    private async void Connect_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            Lock(true);
            if (!int.TryParse(PortBox.Text, out var port) || port is < 1 or > 65535) throw new InvalidOperationException("Enter a TCP port from 1 to 65535.");
            if (string.IsNullOrWhiteSpace(HostBox.Text)) throw new InvalidOperationException("Enter the device address.");
            await DisconnectAsync();
            _session = new ShellSession(HostBox.Text.Trim(), port);
            await _session.ConnectAsync();
            connected=true;
            SessionStatus.Text = "●  Session open";
            Autofill_Click(this,e);
            SwitchPage(0);
            currentFolder=RemotePathBox.Text.Trim();
            AddHistory($"Connected to {HostBox.Text.Trim()}:{port}");
            await RefreshRemoteAsync(false);
        }
        catch (Exception ex) { await DisconnectAsync(); SessionStatus.Text="Connection failed"; Error(ex); }
        finally {Lock(false);}
    }

    private async void Disconnect_Click(object sender, RoutedEventArgs e) => await DisconnectAsync();
    private async Task DisconnectAsync()
    {
        if (_session is not null) await _session.DisposeAsync();
        connected=false;_back.Clear();_forward.Clear();_session = null; SessionStatus.Text = "Not connected"; _allItems.Clear(); ApplyFilter();
    }

    private IPAddress? GetLanAddress() => _session?.LocalIPv4 ?? NetworkInterface.GetAllNetworkInterfaces()
        .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
        .SelectMany(n => n.GetIPProperties().UnicastAddresses)
        .Select(a => a.Address).FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(a));

    private async void SendCommand_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null) { MessageBox.Show("Connect the TCP shell first.", "Device Studio"); return; }
        if (string.IsNullOrWhiteSpace(CommandBox.Text)) return;
        try { Lock(true); await RunTerminalAsync(CommandBox.Text); }
        catch (Exception ex) { AppendTerminal($"ERROR: {ex.Message}"); }
        finally {Lock(false);}
    }
    private async Task<string> RunTerminalAsync(string command,CancellationToken ct=default)
    {
        if (_session is null) throw new InvalidOperationException("No TCP shell connection.");
        AppendTerminal(command.Contains("http://") ? "Transfer request sent" : $"$ {command}");
        var output = await _session.ExecuteAsync(command, TimeSpan.FromSeconds(45),ct);
        AppendTerminal(output);
        return output;
    }
    private void AppendTerminal(string text)
    {
        TerminalBox.AppendText((TerminalBox.Text.Length == 0 ? "" : "\r\n") + text.TrimEnd());
        TerminalBox.ScrollToEnd();
    }

    private async Task RefreshRemoteAsync(bool announce)
    {
        if (_session is null) return;
        var path = RemotePathBox.Text.Trim();
        var output = await RunTerminalAsync($"cd -- {ShellQuote(path)} && for entry in ./* ./.??*; do [ -e \"$entry\" ] || continue; name=${{entry#./}}; [ \"$name\" = \".\" ] && continue; [ \"$name\" = \"..\" ] && continue; if [ -d \"$entry\" ]; then printf 'D\\t%s\\n' \"$name\"; else printf 'F\\t%s\\n' \"$name\"; fi; done");
        _allItems.Clear();
        foreach (var line in output.Replace("\r", "").Split('\n'))
        {
            if (line.Length > 2 && line[1] == '\t' && (line[0] == 'D' || line[0] == 'F')) _allItems.Add(new BrowserItem(line[0] == 'D', line[2..]));
        }
        ApplyFilter();
        if (announce) AddHistory($"Listed {RemotePathBox.Text}: {_allItems.Count} item(s)");
    }

    private async Task NavigateAsync(string target, bool addHistory)
    {
        if (_session is null) return;
        var old = currentFolder;
        var output = await RunTerminalAsync($"cd -- {ShellQuote(target)} && pwd");
        var path = output.Replace("\r", "").Split('\n').LastOrDefault(x => x.StartsWith('/'))?.Trim();
        if (string.IsNullOrWhiteSpace(path)) throw new InvalidOperationException("The device did not return a directory path.");

        RemotePathBox.Text = path;
        await RefreshRemoteAsync(false);
        if (addHistory && old != path) { _back.Push(old); _forward.Clear(); }
    }
    private void FilterBox_TextChanged(object sender, TextChangedEventArgs e) => ApplyFilter();
    private void ApplyFilter()
    {
        if(EmptyHint==null)return;
        var needle = FilterBox?.Text?.Trim() ?? "";
        _visibleItems.Clear();
        foreach (var item in _allItems.Where(i => i.Name.Contains(needle, StringComparison.OrdinalIgnoreCase)).OrderByDescending(i => i.IsDirectory).ThenBy(i => i.Name)) _visibleItems.Add(item);
        UpdateControls();
    }

    private async void Preview_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || RemoteList.SelectedItem is not BrowserItem item || item.IsDirectory) return;
        try { Lock(true); await RunTerminalAsync($"cd -- {ShellQuote(RemotePathBox.Text)} && head -c 32768 -- {ShellQuote(item.Name)}"); }
        catch (Exception ex) { AppendTerminal($"ERROR: {ex.Message}"); }
        finally {Lock(false);}
    }

    private async void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || RemoteList.SelectedItem is not BrowserItem item) { MessageBox.Show("Select a file or folder first.", "Device Studio"); return; }
        string? archive=null;
        using var picker = new Forms.FolderBrowserDialog { Description = "Choose where to save the download" };
        if (picker.ShowDialog() != Forms.DialogResult.OK) return;
        try
        {
            Lock(true);
            var token=BeginTransfer();
            var ip = LocalAddress();
            using var receiver = new OneShotHttpReceiver();
            var stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N")[..8];
            archive = Path.Combine(Path.GetTempPath(), $"device-studio-{stamp}.tar.gz");
            var report = Track("Receiving from device");
            var receive = receiver.ReceiveArchiveAsync(archive, report, token);
            SetProgress("Waiting for device", 0);
            var url = receiver.Url(ip);
            var command = $"cd -- {ShellQuote(RemotePathBox.Text)} && tar -czf - -- {ShellQuote(item.Name)} | curl --fail --request PUT --data-binary @- {ShellQuote(url)}";
            await RunTerminalAsync(command,token);
            await receive.WaitAsync(TimeSpan.FromSeconds(15),token);
            StopBtn.Visibility=Visibility.Collapsed;
            TransferStatus.Text="Extracting…";
            var receivedBytes = new FileInfo(archive).Length;
            var destination = Path.Combine(picker.SelectedPath, $"DeviceStudioDownload-{stamp}");
            await ExtractTarGzSafeAsync(archive, destination);
            SetProgress("Download complete", receivedBytes, receivedBytes);
            AddHistory($"Downloaded {item.Name} to {destination}");
            MessageBox.Show($"Saved to:\n{destination}", "Download complete");
        }
        catch(OperationCanceledException) when(transfer?.IsCancellationRequested==true){await Stopped();}
        catch (Exception ex) { SetProgress("Download failed", 0, 0); AddHistory("Download failed: "+ex.Message); AppendTerminal($"DOWNLOAD ERROR: {ex.Message}"); MessageBox.Show(ex.Message, "Download failed", MessageBoxButton.OK, MessageBoxImage.Error); }
        finally {
            EndTransfer();
            if(archive!=null)try{File.Delete(archive);}catch(IOException){AddHistory("Temporary archive cleanup failed.");}
        }
    }

    private async void UploadRun_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null) { MessageBox.Show("Connect the TCP shell first.", "Device Studio"); return; }
        var dialog = new OpenFileDialog { Filter = "Shell scripts|*.sh", Title = "Choose a .sh file to upload and run" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            if(!dialog.FileName.EndsWith(".sh",StringComparison.OrdinalIgnoreCase)) throw new IOException("Choose a .sh file.");
            if(MessageBox.Show(this,$"Upload and run {Path.GetFileName(dialog.FileName)} on {HostBox.Text}?","Confirm script execution",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            Lock(true);
            var bytes = await File.ReadAllBytesAsync(dialog.FileName);
            var token=BeginTransfer();
            var ip = LocalAddress();
            using var server = new OneShotScriptServer(bytes);
            var report = Track("Sending script");
            var serve = server.ServeAsync(report, token);
            var remote = "/tmp/" + Path.GetFileName(dialog.FileName).Replace(" ", "_");
            SetProgress("Waiting for device", 0, bytes.Length);
            var command = $"curl --fail --location {ShellQuote(server.Url(ip))} -o {ShellQuote(remote)} && chmod +x {ShellQuote(remote)} && /bin/bash {ShellQuote(remote)}";
            await RunTerminalAsync(command,token);
            await serve.WaitAsync(TimeSpan.FromSeconds(15),token);
            SetProgress("Upload and run complete", bytes.Length, bytes.Length);
            AddHistory($"Uploaded and ran {Path.GetFileName(dialog.FileName)}");
        }
        catch(OperationCanceledException) when(transfer?.IsCancellationRequested==true){await Stopped();}
        catch (Exception ex) { SetProgress("Upload failed", 0, 0); AddHistory("Upload failed: "+ex.Message); AppendTerminal($"UPLOAD ERROR: {ex.Message}"); MessageBox.Show(ex.Message, "Upload failed", MessageBoxButton.OK, MessageBoxImage.Error); }
        finally {EndTransfer();}
    }

    private static string ShellQuote(string value) => "'" + value.Replace("'", "'\"'\"'") + "'";
    private static string JoinRemote(string root, string child) => root.TrimEnd('/') + "/" + child;

    private static async Task ExtractTarGzSafeAsync(string archive, string destination)
    {
        await Task.Run(() =>
        {
            Directory.CreateDirectory(destination);
            var root = Path.GetFullPath(destination) + Path.DirectorySeparatorChar;
            using var file = File.OpenRead(archive);
            using var gzip = new GZipStream(file, CompressionMode.Decompress);
            using var reader = new TarReader(gzip, leaveOpen: false);
            TarEntry? entry;
            while ((entry = reader.GetNextEntry()) is not null)
            {
                var relative = entry.Name.Replace('/', Path.DirectorySeparatorChar).TrimStart(Path.DirectorySeparatorChar);
                var target = Path.GetFullPath(Path.Combine(destination, relative));
                if (!target.StartsWith(root, StringComparison.Ordinal)) throw new InvalidDataException("Archive contains an unsafe path.");
                if (entry.EntryType == TarEntryType.Directory) { Directory.CreateDirectory(target); continue; }
                if (entry.EntryType is not (TarEntryType.RegularFile or TarEntryType.V7RegularFile)) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                using var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write);
                entry.DataStream?.CopyTo(output);
            }
        });
    }
}

public sealed record BrowserItem(bool IsDirectory, string Name)
{
    public string Kind=>IsDirectory?"Folder":"File";
    public string Action=>IsDirectory?"Open":"Preview";
    public string Display => IsDirectory ? $"📁  {Name}" : $"📄  {Name}";
}
public sealed record HistoryEntry(DateTime When, string Text)
{
    public string Display => $"{When:HH:mm:ss}  {Text}";
}
public sealed record TransferUpdate(long Bytes, long? Total);

public sealed class ShellSession : IAsyncDisposable
{
    private readonly string _host; private readonly int _port; private readonly SemaphoreSlim _gate = new(1, 1);
    private TcpClient? _client; private StreamReader? _reader; private StreamWriter? _writer;
    public IPAddress? LocalIPv4 {
        get {
            var ip=(_client?.Client.LocalEndPoint as IPEndPoint)?.Address;
            if(ip?.IsIPv4MappedToIPv6==true)ip=ip.MapToIPv4();
            return ip?.AddressFamily==AddressFamily.InterNetwork?ip:null;
        }
    }
    public ShellSession(string host, int port) { _host = host; _port = port; }
    public async Task ConnectAsync()
    {
        _client = new TcpClient();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        await _client.ConnectAsync(_host, _port, timeout.Token);
        var stream = _client.GetStream();
        _reader = new StreamReader(stream, new UTF8Encoding(false), false, 4096, leaveOpen: true);
        _writer = new StreamWriter(stream, new UTF8Encoding(false), 4096, leaveOpen: true) { AutoFlush = true, NewLine = "\n" };
    }
    public async Task<string> ExecuteAsync(string command, TimeSpan timeout,CancellationToken ct=default)
    {
        if (_reader is null || _writer is null) throw new InvalidOperationException("The TCP shell is not connected.");
        await _gate.WaitAsync(ct);
        try
        {
            var marker = "__DEVICE_STUDIO_DONE_" + Guid.NewGuid().ToString("N") + "__";
            await _writer.WriteLineAsync(command);
            await _writer.WriteLineAsync($"printf '\\n{marker}:%s\\n' \"$?\"");
            using var cancel = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cancel.CancelAfter(timeout);
            var output = new StringBuilder();
            while (true)
            {
                var line = await _reader.ReadLineAsync(cancel.Token);
                if (line is null) throw new IOException("The device closed the TCP shell.");
                if (line.StartsWith(marker + ":", StringComparison.Ordinal))
                {
                    var status = line[(marker.Length + 1)..];
                    if (status != "0") throw new IOException($"Device returned exit {status}. " + string.Concat(output.ToString().Trim().TakeLast(512)));
                    return output.ToString();
                }
                output.AppendLine(line);
            }
        }
        finally { _gate.Release(); }
    }
    public async ValueTask DisposeAsync() { _writer?.Dispose(); _reader?.Dispose(); _client?.Dispose(); _gate.Dispose(); await Task.CompletedTask; }
}

public sealed class OneShotHttpReceiver : IDisposable
{
    private readonly TcpListener _listener = new(IPAddress.Any, 0);
    private readonly string _token = Convert.ToHexString(RandomNumberGenerator.GetBytes(18)).ToLowerInvariant();
    public OneShotHttpReceiver() { _listener.Start(1); }
    public string Url(IPAddress address) => $"http://{address}:{((IPEndPoint)_listener.LocalEndpoint).Port}/{_token}";
    public async Task ReceiveArchiveAsync(string destination, IProgress<TransferUpdate> progress, CancellationToken cancellationToken)
    {
        using var client = await _listener.AcceptTcpClientAsync(cancellationToken);
        await using var stream = client.GetStream();
        var request = await HttpWire.ReadLineAsync(stream, cancellationToken) ?? throw new InvalidDataException("No HTTP request received.");
        var headers = await HttpWire.ReadHeadersAsync(stream, cancellationToken);
        if (!request.StartsWith($"PUT /{_token} ", StringComparison.Ordinal)) throw new InvalidDataException("Rejected an unexpected upload request.");
        var total = headers.TryGetValue("content-length", out var length) && long.TryParse(length, out var parsed) ? parsed : (long?)null;
        if (headers.ContainsKey("expect")) await HttpWire.WriteAsciiAsync(stream, "HTTP/1.1 100 Continue\r\n\r\n", cancellationToken);
        await using (var output = File.Create(destination))
        {
            long bytes = headers.TryGetValue("transfer-encoding", out var transfer) && transfer.Contains("chunked", StringComparison.OrdinalIgnoreCase)
                ? await HttpWire.CopyChunkedAsync(stream, output, progress, cancellationToken)
                : await HttpWire.CopyExactAsync(stream, output, total ?? throw new InvalidDataException("The device did not provide a transfer length."), progress, cancellationToken);
            progress.Report(new TransferUpdate(bytes, total));
        }
        await HttpWire.WriteAsciiAsync(stream, "HTTP/1.1 201 Created\r\nConnection: close\r\nContent-Length: 0\r\n\r\n", cancellationToken);
    }
    public void Dispose() => _listener.Stop();
}

public sealed class OneShotScriptServer : IDisposable
{
    private readonly TcpListener _listener = new(IPAddress.Any, 0);
    private readonly string _token = Convert.ToHexString(RandomNumberGenerator.GetBytes(18)).ToLowerInvariant();
    private readonly byte[] _script;
    public OneShotScriptServer(byte[] script) { _script = script; _listener.Start(1); }
    public string Url(IPAddress address) => $"http://{address}:{((IPEndPoint)_listener.LocalEndpoint).Port}/{_token}";
    public async Task ServeAsync(IProgress<TransferUpdate> progress, CancellationToken cancellationToken)
    {
        using var client = await _listener.AcceptTcpClientAsync(cancellationToken);
        await using var stream = client.GetStream();
        var request = await HttpWire.ReadLineAsync(stream, cancellationToken) ?? throw new InvalidDataException("No HTTP request received.");
        await HttpWire.ReadHeadersAsync(stream, cancellationToken);
        if (!request.StartsWith($"GET /{_token} ", StringComparison.Ordinal)) throw new InvalidDataException("Rejected an unexpected download request.");
        await HttpWire.WriteAsciiAsync(stream, $"HTTP/1.1 200 OK\r\nContent-Type: text/x-shellscript\r\nContent-Length: {_script.Length}\r\nConnection: close\r\n\r\n", cancellationToken);
        for (int offset = 0; offset < _script.Length; offset += 64 * 1024)
        {
            var count = Math.Min(64 * 1024, _script.Length - offset);
            await stream.WriteAsync(_script.AsMemory(offset, count), cancellationToken);
            progress.Report(new TransferUpdate(offset + count, _script.Length));
        }
        await stream.FlushAsync(cancellationToken);
    }
    public void Dispose() => _listener.Stop();
}

internal static class HttpWire
{
    public static async Task<string?> ReadLineAsync(Stream stream, CancellationToken ct)
    {
        var bytes = new List<byte>(); var one = new byte[1];
        while (true)
        {
            var n = await stream.ReadAsync(one.AsMemory(0, 1), ct);
            if (n == 0) return bytes.Count == 0 ? null : Encoding.ASCII.GetString(bytes.ToArray());
            if (one[0] == (byte)'\n') return Encoding.ASCII.GetString(bytes.Where(b => b != (byte)'\r').ToArray());
            if (bytes.Count > 64 * 1024) throw new InvalidDataException("HTTP header line is too large.");
            bytes.Add(one[0]);
        }
    }
    public static async Task<Dictionary<string, string>> ReadHeadersAsync(Stream stream, CancellationToken ct)
    {
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        while (true)
        {
            var line = await ReadLineAsync(stream, ct) ?? throw new InvalidDataException("Unexpected end of HTTP headers.");
            if (line.Length == 0) return headers;
            var split = line.IndexOf(':');
            if (split > 0) headers[line[..split].Trim()] = line[(split + 1)..].Trim();
        }
    }
    public static async Task<long> CopyExactAsync(Stream input, Stream output, long count, IProgress<TransferUpdate> progress, CancellationToken ct, long? prior=null)
    {
        var buffer = new byte[64 * 1024]; long done = 0;
        while (done < count)
        {
            var n = await input.ReadAsync(buffer.AsMemory(0, (int)Math.Min(buffer.Length, count - done)), ct);
            if (n == 0) throw new EndOfStreamException("The device ended the upload early.");
            await output.WriteAsync(buffer.AsMemory(0, n), ct); done += n; progress.Report(new TransferUpdate((prior??0)+done, prior.HasValue?null:count));
        }
        return done;
    }
    public static async Task<long> CopyChunkedAsync(Stream input, Stream output, IProgress<TransferUpdate> progress, CancellationToken ct)
    {
        long done = 0;
        while (true)
        {
            var sizeLine = await ReadLineAsync(input, ct) ?? throw new EndOfStreamException("Unexpected end of chunked upload.");
            var sizeText = sizeLine.Split(';')[0].Trim();
            if (!int.TryParse(sizeText, System.Globalization.NumberStyles.HexNumber, null, out var size) || size<0) throw new InvalidDataException("Invalid HTTP chunk length.");
            if (size == 0) { await ReadLineAsync(input, ct); return done; }
            done += await CopyExactAsync(input, output, size, progress, ct, done);
            await ReadLineAsync(input, ct);
        }
    }
    public static Task WriteAsciiAsync(Stream stream, string text, CancellationToken ct) => stream.WriteAsync(Encoding.ASCII.GetBytes(text), ct).AsTask();
}
