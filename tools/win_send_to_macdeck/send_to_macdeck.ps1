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

$useRdp = Test-Path -LiteralPath $ShareRoot
$sentNames = New-Object System.Collections.Generic.List[string]

if ($useRdp) {
    # Mode 1: RDP connected -> instant push via \\tsclient\MacDeck\_win_inbox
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
            $partDst = "$dst.part"
            Copy-Item -LiteralPath $item.FullName -Destination $partDst -Force
            Move-Item -LiteralPath $partDst -Destination $dst -Force
            $sentNames.Add($outName)
        }
    }

    $tipText = "已通过 RDP 推送到手机: "
} else {
    # Mode 2: RDP NOT connected -> queue into local HTTPS inbox (auto-received when phone opens MacDeck)
    $appDir = Join-Path $env:USERPROFILE ".macdeck"
    $inboxJsonPath = Join-Path $appDir "inbox.json"
    $shareLocal = Join-Path $env:USERPROFILE "MacDeckShare"
    $inboxDir = Join-Path $shareLocal "_inbox"

    if (-not (Test-Path -LiteralPath $appDir)) { New-Item -ItemType Directory -Path $appDir -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $inboxDir)) { New-Item -ItemType Directory -Path $inboxDir -Force | Out-Null }

    $items = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $inboxJsonPath) {
        try {
            $existing = Get-Content -LiteralPath $inboxJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($existing) {
                foreach ($x in @($existing)) { $items.Add($x) }
            }
        } catch {}
    }

    foreach ($rawPath in $Paths) {
        if (-not (Test-Path -LiteralPath $rawPath)) { continue }
        $item = Get-Item -LiteralPath $rawPath
        $baseName = $item.Name
        $ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $id = [Guid]::NewGuid().ToString("N").Substring(0, 12)

        if ($item.PSIsContainer) {
            $outName = "$baseName.zip"
            $dst = Join-Path $inboxDir $outName
            if (Test-Path -LiteralPath $dst) {
                $outName = "${baseName}_${ts}.zip"
                $dst = Join-Path $inboxDir $outName
            }
            Compress-Archive -LiteralPath $item.FullName -DestinationPath $dst -Force
        } else {
            $outName = $baseName
            $dst = Join-Path $inboxDir $outName
            if (Test-Path -LiteralPath $dst) {
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($baseName)
                $ext = [System.IO.Path]::GetExtension($baseName)
                $outName = "${stem}_${ts}${ext}"
                $dst = Join-Path $inboxDir $outName
            }
            $partDst = "$dst.part"
            Copy-Item -LiteralPath $item.FullName -Destination $partDst -Force
            Move-Item -LiteralPath $partDst -Destination $dst -Force
        }

        $fi = Get-Item -LiteralPath $dst
        $items.Add([PSCustomObject]@{
            id = $id
            name = $outName
            relPath = "_inbox/$outName"
            size = [int64]$fi.Length
            ts = [int64]$ts
        })
        $sentNames.Add($outName)
    }

    $jsonArr = if ($items.Count -eq 0) { "[]" } elseif ($items.Count -eq 1) { "[" + ($items[0] | ConvertTo-Json -Compress) + "]" } else { $items | ConvertTo-Json -Compress }
    [System.IO.File]::WriteAllText($inboxJsonPath, $jsonArr, (New-Object System.Text.UTF8Encoding($false)))

    # Ensure background HTTPS server is running
    $srvScript = Join-Path $PSScriptRoot "win_fileserver.ps1"
    if (Test-Path -LiteralPath $srvScript) {
        Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $srvScript) -WindowStyle Hidden
    }

    $tipText = "未连 RDP，已加入待发队列（打开手机 MacDeck 自动接收）: "
}

if ($sentNames.Count -gt 0) {
    $summary = if ($sentNames.Count -eq 1) { $sentNames[0] } else { "$($sentNames[0]) 等 $($sentNames.Count) 个文件" }
    try {
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = [System.Drawing.SystemIcons]::Information
        $notify.BalloonTipTitle = "MacDeck 文件传输"
        $notify.BalloonTipText = "$tipText$summary"
        $notify.Visible = $true
        $notify.ShowBalloonTip(3000)
        Start-Sleep -Milliseconds 3200
        $notify.Dispose()
    } catch {}
}
