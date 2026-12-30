param(
    [switch]$ShowToken,
    [switch]$EnsureOnly
)

$ErrorActionPreference = "Stop"

$AppDir = Join-Path $env:USERPROFILE ".macdeck"
$ConfigPath = Join-Path $AppDir "config.json"
$CertPemPath = Join-Path $AppDir "cert.pem"
$InboxJsonPath = Join-Path $AppDir "inbox.json"
$DefaultRoot = Join-Path $env:USERPROFILE "MacDeckShare"
$DefaultPort = 15910

if (-not (Test-Path -LiteralPath $AppDir)) {
    New-Item -ItemType Directory -Path $AppDir -Force | Out-Null
}

function Get-LanIps {
    $ips = New-Object System.Collections.Generic.List[string]
    $ips.Add("127.0.0.1")
    try {
        $addrs = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName())
        foreach ($a in $addrs) {
            if ($a.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                $s = $a.IPAddressToString
                if (-not $ips.Contains($s) -and -not $s.StartsWith("169.254.")) {
                    $ips.Add($s)
                }
            }
        }
    } catch {}
    return $ips
}

function Get-PrimaryLanIp {
    try {
        $sock = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Dgram, [System.Net.Sockets.ProtocolType]::Udp)
        $sock.Connect("192.168.1.1", 80)
        $ip = ([System.Net.IPEndPoint]$sock.LocalEndPoint).Address.IPAddressToString
        $sock.Close()
        return $ip
    } catch {
        $ips = Get-LanIps
        foreach ($ip in $ips) {
            if ($ip -ne "127.0.0.1") { return $ip }
        }
        return "127.0.0.1"
    }
}

function New-RandomToken {
    $bytes = New-Object byte[] 24
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    return [Convert]::ToBase64String($bytes).Replace("+", "-").Replace("/", "_").TrimEnd("=")
}

# Load or create config.json
$cfg = $null
if (Test-Path -LiteralPath $ConfigPath) {
    try {
        $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch { $cfg = $null }
}

$needSave = $false
if (-not $cfg) {
    $cfg = [PSCustomObject]@{
        token = New-RandomToken
        root = $DefaultRoot
        port = $DefaultPort
    }
    $needSave = $true
} else {
    if (-not $cfg.token) { $cfg | Add-Member -NotePropertyName token -NotePropertyValue (New-RandomToken) -Force; $needSave = $true }
    if (-not $cfg.root) { $cfg | Add-Member -NotePropertyName root -NotePropertyValue $DefaultRoot -Force; $needSave = $true }
    if (-not $cfg.port) { $cfg | Add-Member -NotePropertyName port -NotePropertyValue $DefaultPort -Force; $needSave = $true }
}

if (-not (Test-Path -LiteralPath $cfg.root)) {
    New-Item -ItemType Directory -Path $cfg.root -Force | Out-Null
}
$inboxDir = Join-Path $cfg.root "_inbox"
if (-not (Test-Path -LiteralPath $inboxDir)) {
    New-Item -ItemType Directory -Path $inboxDir -Force | Out-Null
}

if ($needSave -or -not (Test-Path -LiteralPath $ConfigPath)) {
    $jsonOut = $cfg | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($ConfigPath, $jsonOut, (New-Object System.Text.UTF8Encoding($false)))
}

# Ensure self-signed TLS certificate in Cert:\CurrentUser\My (no Admin needed)
function Ensure-TlsCert {
    $lanIps = Get-LanIps
    $cert = Get-ChildItem -Path Cert:\CurrentUser\My | Where-Object {
        $_.Subject -eq "CN=MacDeck-Local-FileServer" -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(30)
    } | Sort-Object NotAfter -Descending | Select-Object -First 1

    # Verify existing cert includes current LAN IP in SAN
    $needNew = ($null -eq $cert)
    if (-not $needNew) {
        try {
            $sanExt = $cert.Extensions | Where-Object { $_.Oid.Value -eq "2.5.29.17" } | Select-Object -First 1
            if ($null -eq $sanExt) {
                $needNew = $true
            } else {
                $sanText = $sanExt.Format($false)
                $primary = Get-PrimaryLanIp
                if ($primary -ne "127.0.0.1" -and $sanText -notmatch [regex]::Escape($primary)) {
                    $needNew = $true
                }
            }
            $bcExt = $cert.Extensions | Where-Object { $_.Oid.Value -eq "2.5.29.19" } | Select-Object -First 1
            if ($null -eq $bcExt -or -not ($bcExt -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]) -or -not $bcExt.CertificateAuthority) {
                $needNew = $true
            }
        } catch {
            $needNew = $true
        }
    }

    if ($needNew) {
        $sanParts = @()
        foreach ($ip in $lanIps) {
            $sanParts += "IPAddress=$ip"
        }
        $sanStr = "2.5.29.17={text}" + ($sanParts -join "&")
        $cert = New-SelfSignedCertificate `
            -CertStoreLocation "Cert:\CurrentUser\My" `
            -Subject "CN=MacDeck-Local-FileServer" `
            -KeyAlgorithm RSA `
            -KeyLength 2048 `
            -HashAlgorithm SHA256 `
            -KeyUsage DigitalSignature,KeyEncipherment,CertSign `
            -KeyExportPolicy Exportable `
            -NotAfter (Get-Date).AddYears(3) `
            -TextExtension @($sanStr, "2.5.29.19={text}CA=true", "2.5.29.37={text}1.3.6.1.5.5.7.3.1")
    }

    # Export PEM for TOFU pinning (skip rewrite if identical to avoid concurrent lock)
    $rawDer = $cert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert)
    $b64 = [Convert]::ToBase64String($rawDer, [Base64FormattingOptions]::InsertLineBreaks)
    $pem = "-----BEGIN CERTIFICATE-----`n$b64`n-----END CERTIFICATE-----`n"
    $existingPem = ""
    if (Test-Path -LiteralPath $CertPemPath) {
        try { $existingPem = [System.IO.File]::ReadAllText($CertPemPath, (New-Object System.Text.UTF8Encoding($false))) } catch {}
    }
    if ($existingPem -ne $pem) {
        $tmpPem = "$CertPemPath.$PID.tmp"
        [System.IO.File]::WriteAllText($tmpPem, $pem, (New-Object System.Text.UTF8Encoding($false)))
        try {
            Move-Item -LiteralPath $tmpPem -Destination $CertPemPath -Force
        } catch {
            Remove-Item -LiteralPath $tmpPem -Force -ErrorAction SilentlyContinue
        }
    }

    return $cert
}

$tlsCert = Ensure-TlsCert

if ($ShowToken) {
    $lanIp = Get-PrimaryLanIp
    $fp = ""
    if (Test-Path -LiteralPath $CertPemPath) {
        try {
            $cObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($CertPemPath)
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $hash = $sha.ComputeHash($cObj.RawData)
            $fp = (($hash | ForEach-Object { $_.ToString("X2") }) -join ":")
            $sha.Dispose()
        } catch {}
    }
    $encHost = [Uri]::EscapeDataString($lanIp)
    $encTok = [Uri]::EscapeDataString([string]$cfg.token)
    $encFp = [Uri]::EscapeDataString($fp)
    $pairUri = "macdeck://pair?host=${encHost}&port=$($cfg.port)&token=${encTok}&os=win&fp=${encFp}"
    Write-Host "MacDeck Windows 安全文件服务" -ForegroundColor Cyan
    Write-Host "  地址: https://${lanIp}:$($cfg.port)"
    Write-Host "  目录: $($cfg.root)"
    Write-Host "  Token: $($cfg.token)" -ForegroundColor Green
    if ($fp) { Write-Host "  证书指纹: $fp" }
    Write-Host "  配对码: $pairUri" -ForegroundColor Yellow
    exit 0
}

if ($EnsureOnly) {
    exit 0
}

# Single-instance check: if port is already listening locally, exit cleanly
try {
    $probe = New-Object System.Net.Sockets.TcpClient
    $ar = $probe.BeginConnect("127.0.0.1", [int]$cfg.port, $null, $null)
    if ($ar.AsyncWaitHandle.WaitOne(250, $false)) {
        try { $probe.EndConnect($ar); $probe.Close(); exit 0 } catch {}
    }
    $probe.Close()
} catch {}

$csharp = @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using System.Drawing;
using System.Drawing.Imaging;

public class MacDeckWinServer
{
    private readonly int _port;
    private readonly string _rootFull;
    private readonly string _token;
    private readonly string _inboxJsonPath;
    private readonly string _certPem;
    private readonly string _fingerprint;
    private readonly X509Certificate2 _cert;
    private readonly object _authLock = new object();
    private readonly object _inboxLock = new object();
    private readonly Dictionary<string, long[]> _authFails = new Dictionary<string, long[]>();
    private const long MAX_UPLOAD_BYTES = 2L * 1024 * 1024 * 1024; // 2 GB
    private const int MAX_AUTH_FAILS = 5;
    private const long BAN_SECONDS = 60;

    public MacDeckWinServer(int port, string rootDir, string token, string inboxJsonPath, string certPem, X509Certificate2 cert)
    {
        _port = port;
        _rootFull = Path.GetFullPath(rootDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        _token = token;
        _inboxJsonPath = inboxJsonPath;
        _certPem = certPem;
        _cert = cert;

        using (var sha = SHA256.Create())
        {
            byte[] hash = sha.ComputeHash(cert.RawData);
            var sb = new StringBuilder();
            for (int i = 0; i < hash.Length; i++)
            {
                if (i > 0) sb.Append(':');
                sb.Append(hash[i].ToString("X2"));
            }
            _fingerprint = sb.ToString();
        }
    }

    public void Run()
    {
        var listener = new TcpListener(IPAddress.Any, _port);
        listener.Start();
        while (true)
        {
            TcpClient client = listener.AcceptTcpClient();
            ThreadPool.QueueUserWorkItem(_ => HandleClient(client));
        }
    }

    private static bool IsLanIp(IPAddress ip)
    {
        if (ip == null) return false;
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        if (IPAddress.IsLoopback(ip)) return true;
        if (ip.AddressFamily == AddressFamily.InterNetwork)
        {
            byte[] b = ip.GetAddressBytes();
            if (b[0] == 10) return true;
            if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
            if (b[0] == 192 && b[1] == 168) return true;
            if (b[0] == 169 && b[1] == 254) return true;
        }
        return false;
    }

    private static bool ConstantTimeEquals(string a, string b)
    {
        if (a == null || b == null) return false;
        byte[] ba = Encoding.UTF8.GetBytes(a);
        byte[] bb = Encoding.UTF8.GetBytes(b);
        int diff = ba.Length ^ bb.Length;
        int len = Math.Min(ba.Length, bb.Length);
        for (int i = 0; i < len; i++) diff |= (ba[i] ^ bb[i]);
        return diff == 0;
    }

    private string SafeResolve(string relPath)
    {
        string clean = (relPath ?? "").Trim().TrimStart('/', '\\').Replace('/', Path.DirectorySeparatorChar);
        string combined = string.IsNullOrEmpty(clean) ? _rootFull : Path.Combine(_rootFull, clean);
        string full = Path.GetFullPath(combined).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        if (!full.Equals(_rootFull, StringComparison.OrdinalIgnoreCase) &&
            !full.StartsWith(_rootFull + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }
        return full;
    }

    private static void SendResponse(Stream stream, int code, string statusText, string contentType, byte[] body)
    {
        if (body == null) body = new byte[0];
        string header = string.Format(
            "HTTP/1.1 {0} {1}\r\nContent-Type: {2}\r\nContent-Length: {3}\r\nConnection: close\r\n\r\n",
            code, statusText, contentType, body.Length);
        byte[] hb = Encoding.ASCII.GetBytes(header);
        stream.Write(hb, 0, hb.Length);
        if (body.Length > 0) stream.Write(body, 0, body.Length);
        stream.Flush();
    }

    private static void SendJson(Stream stream, int code, object obj)
    {
        var js = new JavaScriptSerializer();
        js.MaxJsonLength = 32 * 1024 * 1024;
        string json = js.Serialize(obj);
        string status = code == 200 ? "OK" : (code == 401 ? "Unauthorized" : (code == 403 ? "Forbidden" : (code == 404 ? "Not Found" : (code == 413 ? "Payload Too Large" : (code == 429 ? "Too Many Requests" : "Bad Request")))));
        SendResponse(stream, code, status, "application/json; charset=utf-8", Encoding.UTF8.GetBytes(json));
    }

    private bool CheckAuth(string ip, Dictionary<string, string> headers, Stream stream)
    {
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_authLock)
        {
            long[] rec;
            if (_authFails.TryGetValue(ip, out rec) && rec[1] > now)
            {
                SendJson(stream, 429, new { ok = false, error = "Too many failed attempts" });
                return false;
            }
        }
        string tok = headers.ContainsKey("x-macdeck-token") ? headers["x-macdeck-token"].Trim() : "";
        if (ConstantTimeEquals(tok, _token))
        {
            lock (_authLock) { _authFails.Remove(ip); }
            return true;
        }
        lock (_authLock)
        {
            long[] rec;
            if (!_authFails.TryGetValue(ip, out rec)) rec = new long[] { 0, 0 };
            rec[0]++;
            if (rec[0] >= MAX_AUTH_FAILS) { rec[0] = 0; rec[1] = now + BAN_SECONDS; }
            _authFails[ip] = rec;
        }
        SendJson(stream, 401, new { ok = false, error = "Invalid token" });
        return false;
    }

    private List<Dictionary<string, object>> ReadInboxPruned()
    {
        lock (_inboxLock)
        {
            var result = new List<Dictionary<string, object>>();
            if (!File.Exists(_inboxJsonPath)) return result;
            try
            {
                string raw = File.ReadAllText(_inboxJsonPath, Encoding.UTF8);
                var js = new JavaScriptSerializer();
                var arr = js.Deserialize<List<Dictionary<string, object>>>(raw);
                if (arr == null) return result;
                long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                bool changed = false;
                foreach (var item in arr)
                {
                    if (!item.ContainsKey("relPath")) { changed = true; continue; }
                    string rel = Convert.ToString(item["relPath"]);
                    string full = SafeResolve(rel);
                    long ts = item.ContainsKey("ts") ? Convert.ToInt64(item["ts"]) : now;
                    if (full == null || !File.Exists(full) || (now - ts) > 86400)
                    {
                        if (full != null && File.Exists(full)) { try { File.Delete(full); } catch {} }
                        changed = true;
                        continue;
                    }
                    result.Add(item);
                }
                if (changed) WriteInboxInternal(result);
            }
            catch {}
            return result;
        }
    }

    private void WriteInboxInternal(List<Dictionary<string, object>> items)
    {
        var js = new JavaScriptSerializer();
        string tmp = _inboxJsonPath + ".tmp";
        File.WriteAllText(tmp, js.Serialize(items), new UTF8Encoding(false));
        if (File.Exists(_inboxJsonPath)) File.Delete(_inboxJsonPath);
        File.Move(tmp, _inboxJsonPath);
    }

    private static Dictionary<string, string> ParseQuery(string query)
    {
        var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (string.IsNullOrEmpty(query)) return dict;
        if (query.StartsWith("?")) query = query.Substring(1);
        foreach (var part in query.Split('&'))
        {
            if (string.IsNullOrEmpty(part)) continue;
            int eq = part.IndexOf('=');
            if (eq < 0) dict[Uri.UnescapeDataString(part)] = "";
            else dict[Uri.UnescapeDataString(part.Substring(0, eq))] = Uri.UnescapeDataString(part.Substring(eq + 1).Replace('+', ' '));
        }
        return dict;
    }

    private void HandleClient(TcpClient client)
    {
        using (client)
        {
            client.ReceiveTimeout = 30000;
            client.SendTimeout = 30000;
            try
            {
                var remoteEp = client.Client.RemoteEndPoint as IPEndPoint;
                IPAddress remoteIp = remoteEp != null ? remoteEp.Address : null;
                if (!IsLanIp(remoteIp)) return;
                string ipStr = remoteIp.ToString();

                using (var ssl = new SslStream(client.GetStream(), false))
                {
                    ssl.AuthenticateAsServer(_cert, false, SslProtocols.Tls12, false);

                    // Read HTTP header up to \r\n\r\n
                    var headerBuf = new MemoryStream();
                    byte[] tmp = new byte[4096];
                    int headerEnd = -1;
                    while (headerEnd < 0 && headerBuf.Length < 65536)
                    {
                        int n = ssl.Read(tmp, 0, tmp.Length);
                        if (n <= 0) return;
                        headerBuf.Write(tmp, 0, n);
                        byte[] arr = headerBuf.GetBuffer();
                        int len = (int)headerBuf.Length;
                        for (int i = 0; i <= len - 4; i++)
                        {
                            if (arr[i] == 13 && arr[i + 1] == 10 && arr[i + 2] == 13 && arr[i + 3] == 10)
                            {
                                headerEnd = i + 4;
                                break;
                            }
                        }
                    }
                    if (headerEnd < 0) return;

                    byte[] allRead = headerBuf.ToArray();
                    string headerStr = Encoding.ASCII.GetString(allRead, 0, headerEnd - 4);
                    int leftoverLen = allRead.Length - headerEnd;
                    byte[] leftover = new byte[leftoverLen];
                    if (leftoverLen > 0) Array.Copy(allRead, headerEnd, leftover, 0, leftoverLen);

                    string[] lines = headerStr.Split(new[] { "\r\n" }, StringSplitOptions.None);
                    if (lines.Length == 0) return;
                    string[] reqParts = lines[0].Split(' ');
                    if (reqParts.Length < 2) return;
                    string method = reqParts[0].ToUpperInvariant();
                    string rawTarget = reqParts[1];
                    int qIdx = rawTarget.IndexOf('?');
                    string path = qIdx >= 0 ? rawTarget.Substring(0, qIdx) : rawTarget;
                    var qs = ParseQuery(qIdx >= 0 ? rawTarget.Substring(qIdx) : "");

                    var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    for (int i = 1; i < lines.Length; i++)
                    {
                        int col = lines[i].IndexOf(':');
                        if (col > 0) headers[lines[i].Substring(0, col).Trim()] = lines[i].Substring(col + 1).Trim();
                    }

                    long contentLength = 0;
                    if (headers.ContainsKey("content-length")) long.TryParse(headers["content-length"], out contentLength);

                    // Public endpoints (LAN only)
                    if (method == "GET" && path == "/api/ping")
                    {
                        SendJson(ssl, 200, new { ok = true, version = 1, os = "windows", fingerprint = _fingerprint });
                        return;
                    }
                    if (method == "GET" && path == "/api/cert")
                    {
                        SendJson(ssl, 200, new { ok = true, pem = _certPem, fingerprint = _fingerprint });
                        return;
                    }

                    if (!CheckAuth(ipStr, headers, ssl)) return;

                    if (method == "GET" && path == "/api/stat")
                    {
                        string rel = qs.ContainsKey("path") ? qs["path"] : "";
                        string target = SafeResolve(rel);
                        if (target == null || !File.Exists(target))
                        {
                            SendJson(ssl, 200, new { ok = true, exists = false, size = 0L, headHex = "" });
                            return;
                        }
                        long sz = new FileInfo(target).Length;
                        string headHex = "";
                        if (sz > 0)
                        {
                            try
                            {
                                using (var fs = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                                {
                                    byte[] hb = new byte[(int)Math.Min(64, sz)];
                                    int n = fs.Read(hb, 0, hb.Length);
                                    var sb = new StringBuilder(n * 2);
                                    for (int i = 0; i < n; i++) sb.Append(hb[i].ToString("x2"));
                                    headHex = sb.ToString();
                                }
                            }
                            catch {}
                        }
                        SendJson(ssl, 200, new { ok = true, exists = true, size = sz, headHex = headHex });
                        return;
                    }

                    if (method == "GET" && path == "/api/clipboard")
                    {
                        string kind = qs.ContainsKey("type") ? qs["type"] : "text";
                        if (kind == "image")
                        {
                            byte[] pngBytes = null;
                            var t = new Thread(() =>
                            {
                                try
                                {
                                    if (Clipboard.ContainsImage())
                                    {
                                        using (Image img = Clipboard.GetImage())
                                        using (var ms = new MemoryStream())
                                        {
                                            img.Save(ms, ImageFormat.Png);
                                            pngBytes = ms.ToArray();
                                        }
                                    }
                                }
                                catch {}
                            });
                            t.SetApartmentState(ApartmentState.STA);
                            t.Start();
                            t.Join(2500);
                            if (pngBytes != null && pngBytes.Length > 0)
                            {
                                SendResponse(ssl, 200, "OK", "image/png", pngBytes);
                                return;
                            }
                            SendJson(ssl, 404, new { ok = false, error = "Windows 剪贴板当前没有图片" });
                            return;
                        }
                        else
                        {
                            string clipText = "";
                            var t = new Thread(() =>
                            {
                                try
                                {
                                    if (Clipboard.ContainsText()) clipText = Clipboard.GetText() ?? "";
                                }
                                catch {}
                            });
                            t.SetApartmentState(ApartmentState.STA);
                            t.Start();
                            t.Join(2000);
                            string rev = "";
                            if (!string.IsNullOrEmpty(clipText))
                            {
                                using (var sha = System.Security.Cryptography.SHA256.Create())
                                {
                                    byte[] hash = sha.ComputeHash(Encoding.UTF8.GetBytes(clipText));
                                    rev = BitConverter.ToString(hash).Replace("-", "").ToLowerInvariant().Substring(0, 16);
                                }
                            }
                            string since = qs.ContainsKey("since") ? qs["since"] : "";
                            if (!string.IsNullOrEmpty(since) && since == rev)
                            {
                                SendJson(ssl, 200, new { ok = true, changed = false, rev = rev });
                            }
                            else
                            {
                                SendJson(ssl, 200, new { ok = true, changed = true, rev = rev, text = clipText });
                            }
                            return;
                        }
                    }

                    if (method == "GET" && path == "/api/inbox")
                    {
                        var items = ReadInboxPruned();
                        SendJson(ssl, 200, new { ok = true, items = items });
                        return;
                    }

                    if (method == "GET" && path == "/api/list")
                    {
                        string rel = qs.ContainsKey("path") ? qs["path"] : "";
                        string target = SafeResolve(rel);
                        if (target == null || !Directory.Exists(target))
                        {
                            SendJson(ssl, 404, new { ok = false, error = "Directory not found" });
                            return;
                        }
                        var entries = new List<object>();
                        foreach (var dir in Directory.GetDirectories(target))
                        {
                            var di = new DirectoryInfo(dir);
                            long mtime = new DateTimeOffset(di.LastWriteTimeUtc).ToUnixTimeSeconds();
                            entries.Add(new { name = di.Name, isDir = true, size = 0L, mtime = mtime });
                        }
                        foreach (var file in Directory.GetFiles(target))
                        {
                            var fi = new FileInfo(file);
                            if (fi.Name.EndsWith(".part", StringComparison.OrdinalIgnoreCase)) continue;
                            long mtime = new DateTimeOffset(fi.LastWriteTimeUtc).ToUnixTimeSeconds();
                            entries.Add(new { name = fi.Name, isDir = false, size = fi.Length, mtime = mtime });
                        }
                        SendJson(ssl, 200, new { ok = true, path = rel, entries = entries });
                        return;
                    }

                    if (method == "GET" && path == "/api/file")
                    {
                        string rel = qs.ContainsKey("path") ? qs["path"] : "";
                        string target = SafeResolve(rel);
                        if (target == null || !File.Exists(target))
                        {
                            SendJson(ssl, 404, new { ok = false, error = "File not found" });
                            return;
                        }
                        var fi = new FileInfo(target);
                        string hdr = string.Format(
                            "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: {0}\r\nConnection: close\r\n\r\n",
                            fi.Length);
                        byte[] hb = Encoding.ASCII.GetBytes(hdr);
                        ssl.Write(hb, 0, hb.Length);
                        using (var fs = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read))
                        {
                            byte[] buf = new byte[65536];
                            int n;
                            while ((n = fs.Read(buf, 0, buf.Length)) > 0)
                            {
                                ssl.Write(buf, 0, n);
                            }
                        }
                        ssl.Flush();
                        return;
                    }

                    if (method == "PUT" && path == "/api/file")
                    {
                        string rel = qs.ContainsKey("path") ? qs["path"] : "";
                        string target = SafeResolve(rel);
                        if (target == null) { SendJson(ssl, 403, new { ok = false, error = "Invalid path" }); return; }
                        long offset = 0;
                        if (qs.ContainsKey("offset")) long.TryParse(qs["offset"], out offset);
                        bool append = qs.ContainsKey("append") && qs["append"] == "1";
                        if (offset < 0 || contentLength < 0 || (offset + contentLength) > MAX_UPLOAD_BYTES)
                        {
                            SendJson(ssl, 413, new { ok = false, error = "File exceeds 2GB limit" });
                            return;
                        }
                        string parent = Path.GetDirectoryName(target);
                        if (!Directory.Exists(parent)) Directory.CreateDirectory(parent);
                        FileMode mode = (append || offset > 0) ? FileMode.OpenOrCreate : FileMode.Create;
                        using (var fs = new FileStream(target, mode, FileAccess.Write, FileShare.None))
                        {
                            if (offset > 0) fs.Seek(offset, SeekOrigin.Begin);
                            else if (append) fs.Seek(0, SeekOrigin.End);
                            long rem = contentLength;
                            if (leftoverLen > 0 && rem > 0)
                            {
                                int take = (int)Math.Min(leftoverLen, rem);
                                fs.Write(leftover, 0, take);
                                rem -= take;
                            }
                            byte[] buf = new byte[65536];
                            while (rem > 0)
                            {
                                int n = ssl.Read(buf, 0, (int)Math.Min(buf.Length, rem));
                                if (n <= 0) break;
                                fs.Write(buf, 0, n);
                                rem -= n;
                            }
                        }
                        SendJson(ssl, 200, new { ok = true, size = new FileInfo(target).Length });
                        return;
                    }

                    if (method == "DELETE" && path == "/api/file")
                    {
                        string rel = qs.ContainsKey("path") ? qs["path"] : "";
                        string target = SafeResolve(rel);
                        if (target == null || target.Equals(_rootFull, StringComparison.OrdinalIgnoreCase))
                        {
                            SendJson(ssl, 403, new { ok = false, error = "Invalid path" });
                            return;
                        }
                        if (File.Exists(target)) File.Delete(target);
                        else if (Directory.Exists(target)) Directory.Delete(target, true);
                        else { SendJson(ssl, 404, new { ok = false, error = "Not found" }); return; }
                        SendJson(ssl, 200, new { ok = true });
                        return;
                    }

                    if (method == "POST" && (path == "/api/inbox/ack" || path == "/api/mkdir" || path == "/api/clipboard"))
                    {
                        if (contentLength > 1024 * 1024) { SendJson(ssl, 413, new { ok = false, error = "Body too large" }); return; }
                        byte[] bodyBytes = new byte[contentLength];
                        int pos = 0;
                        if (leftoverLen > 0 && contentLength > 0)
                        {
                            int take = (int)Math.Min(leftoverLen, contentLength);
                            Array.Copy(leftover, 0, bodyBytes, 0, take);
                            pos += take;
                        }
                        while (pos < contentLength)
                        {
                            int n = ssl.Read(bodyBytes, pos, (int)contentLength - pos);
                            if (n <= 0) break;
                            pos += n;
                        }
                        string bodyStr = pos > 0 ? Encoding.UTF8.GetString(bodyBytes, 0, pos) : "";
                        Dictionary<string, object> payload = new Dictionary<string, object>();
                        if (!string.IsNullOrWhiteSpace(bodyStr))
                        {
                            try
                            {
                                var js = new JavaScriptSerializer();
                                payload = js.Deserialize<Dictionary<string, object>>(bodyStr) ?? new Dictionary<string, object>();
                            }
                            catch {}
                        }

                        if (path == "/api/inbox/ack")
                        {
                            string id = qs.ContainsKey("id") ? qs["id"] : (payload.ContainsKey("id") ? Convert.ToString(payload["id"]) : "");
                            lock (_inboxLock)
                            {
                                var items = ReadInboxPruned();
                                var kept = new List<Dictionary<string, object>>();
                                foreach (var it in items)
                                {
                                    string itId = it.ContainsKey("id") ? Convert.ToString(it["id"]) : "";
                                    if (!string.IsNullOrEmpty(id) && itId == id)
                                    {
                                        string rel = it.ContainsKey("relPath") ? Convert.ToString(it["relPath"]) : "";
                                        string full = SafeResolve(rel);
                                        if (full != null && File.Exists(full)) { try { File.Delete(full); } catch {} }
                                    }
                                    else kept.Add(it);
                                }
                                WriteInboxInternal(kept);
                            }
                            SendJson(ssl, 200, new { ok = true });
                            return;
                        }
                        else if (path == "/api/clipboard")
                        {
                            string txt = payload.ContainsKey("text") ? Convert.ToString(payload["text"]) : "";
                            if (string.IsNullOrEmpty(txt))
                            {
                                SendJson(ssl, 400, new { ok = false, error = "Empty text" });
                                return;
                            }
                            bool clipOk = false;
                            var t = new Thread(() =>
                            {
                                try { Clipboard.SetText(txt); clipOk = true; } catch {}
                            });
                            t.SetApartmentState(ApartmentState.STA);
                            t.Start();
                            t.Join(2000);
                            if (!clipOk)
                            {
                                SendJson(ssl, 500, new { ok = false, error = "Clipboard write failed" });
                                return;
                            }
                            SendJson(ssl, 200, new { ok = true });
                            return;
                        }
                        else
                        {
                            string rel = qs.ContainsKey("path") ? qs["path"] : (payload.ContainsKey("path") ? Convert.ToString(payload["path"]) : "");
                            string target = SafeResolve(rel);
                            if (target == null) { SendJson(ssl, 403, new { ok = false, error = "Invalid path" }); return; }
                            Directory.CreateDirectory(target);
                            SendJson(ssl, 200, new { ok = true });
                            return;
                        }
                    }

                    SendJson(ssl, 404, new { ok = false, error = "Unknown endpoint" });
                }
            }
            catch {}
        }
    }
}
"@

Add-Type -TypeDefinition $csharp -ReferencedAssemblies @("System.Web.Extensions", "System.Windows.Forms", "System.Drawing")

$pemText = [System.IO.File]::ReadAllText($CertPemPath, (New-Object System.Text.UTF8Encoding($false)))
$srv = New-Object MacDeckWinServer([int]$cfg.port, [string]$cfg.root, [string]$cfg.token, [string]$InboxJsonPath, [string]$pemText, $tlsCert)
$srv.Run()
