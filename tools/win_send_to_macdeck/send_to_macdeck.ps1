param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Paths
)

$ErrorActionPreference = "Stop"
$ShareRoot = "\\tsclient\MacDeck"

Add-Type -AssemblyName System.Windows.Forms

if (-not $Paths -or $Paths.Count -eq 0) {
    exit 0
}

if (-not (Test-Path -LiteralPath $ShareRoot)) {
    [System.Windows.Forms.MessageBox]::Show(
        "未检测到 MacDeck 共享盘 (\\tsclient\MacDeck)。`n请先在手机上使用 MacDeck 连接此 Windows 远程桌面。",
        "发送到 MacDeck 手机",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    ) | Out-Null
    exit 1
}

$sentNames = New-Object System.Collections.Generic.List[string]
$inboxDir = Join-Path $ShareRoot "_win_inbox"
if (-not (Test-Path -LiteralPath $inboxDir)) {
    New-Item -ItemType Directory -Path $inboxDir -Force | Out-Null
}

foreach ($rawPath in $Paths) {
    if (-not (Test-Path -LiteralPath $rawPath)) { continue }
    $item = Get-Item -LiteralPath $rawPath
    $baseName = $item.Name
    $ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    if ($item.PSIsContainer) {
        $outName = "$baseName.zip"
        $dst = Join-Path $inboxDir $outName
        if (Test-Path -LiteralPath $dst) {
            $outName = "${baseName}_${ts}.zip"
            $dst = Join-Path $inboxDir $outName
        }
        $tmpZip = Join-Path $env:TEMP "macdeck_${ts}_$outName"
        if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force }
        Compress-Archive -LiteralPath $item.FullName -DestinationPath $tmpZip -Force
        Copy-Item -LiteralPath $tmpZip -Destination $dst -Force
        Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue
        $sentNames.Add($outName)
    } else {
        $outName = $baseName
        $dst = Join-Path $inboxDir $outName
        if (Test-Path -LiteralPath $dst) {
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($baseName)
            $ext = [System.IO.Path]::GetExtension($baseName)
            $outName = "${stem}_${ts}${ext}"
            $dst = Join-Path $inboxDir $outName
        }
        # Copy via .part temp file then rename so the phone never reads a half-written file
        $partDst = "$dst.part"
        Copy-Item -LiteralPath $item.FullName -Destination $partDst -Force
        Move-Item -LiteralPath $partDst -Destination $dst -Force
        $sentNames.Add($outName)
    }
}

if ($sentNames.Count -gt 0) {
    $summary = if ($sentNames.Count -eq 1) { $sentNames[0] } else { "$($sentNames[0]) 等 $($sentNames.Count) 个文件" }
    try {
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = [System.Drawing.SystemIcons]::Information
        $notify.BalloonTipTitle = "MacDeck 文件传输"
        $notify.BalloonTipText = "已推送到手机: $summary"
        $notify.Visible = $true
        $notify.ShowBalloonTip(3000)
        Start-Sleep -Milliseconds 3200
        $notify.Dispose()
    } catch {
        # Fallback silent completion
    }
}
