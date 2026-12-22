$ErrorActionPreference = "Stop"
$menuTitle = "发送到 MacDeck 手机"
$installDir = Join-Path $env:LOCALAPPDATA "MacDeck"
New-Item -ItemType Directory -Path $installDir -Force | Out-Null

$srcSend = Join-Path $PSScriptRoot "send_to_macdeck.ps1"
$dstSend = Join-Path $installDir "send_to_macdeck.ps1"
Copy-Item -LiteralPath $srcSend -Destination $dstSend -Force

$srcSrv = Join-Path $PSScriptRoot "win_fileserver.ps1"
$dstSrv = Join-Path $installDir "win_fileserver.ps1"
Copy-Item -LiteralPath $srcSrv -Destination $dstSrv -Force

$psCmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $dstSend + '" "%1"'

# 1. File right-click menu (HKCU, no Admin required)
$fileKey = "HKCU:\Software\Classes\*\shell\SendToMacDeck"
New-Item -Path "$fileKey\command" -Force | Out-Null
Set-Item -Path $fileKey -Value $menuTitle
Set-ItemProperty -Path $fileKey -Name "Icon" -Value "shell32.dll,259"
Set-Item -Path "$fileKey\command" -Value $psCmd

# 2. Folder right-click menu (auto-zips)
$dirKey = "HKCU:\Software\Classes\Directory\shell\SendToMacDeck"
New-Item -Path "$dirKey\command" -Force | Out-Null
Set-Item -Path $dirKey -Value $menuTitle
Set-ItemProperty -Path $dirKey -Name "Icon" -Value "shell32.dll,259"
Set-Item -Path "$dirKey\command" -Value $psCmd

# 3. Send To menu shortcut (supports multi-file selection)
$sendToDir = [Environment]::GetFolderPath("SendTo")
$lnkPath = Join-Path $sendToDir "$menuTitle.lnk"
$wsh = New-Object -ComObject WScript.Shell
$sc = $wsh.CreateShortcut($lnkPath)
$sc.TargetPath = "powershell.exe"
$sc.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $dstSend + '"'
$sc.IconLocation = "shell32.dll,259"
$sc.Save()

# 4. Register HKCU Run autostart for local HTTPS companion file server (no Admin required)
$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$srvCmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $dstSrv + '"'
Set-ItemProperty -Path $runKey -Name "MacDeckFileServer" -Value $srvCmd

# 5. Stop any old win_fileserver.ps1, refresh TLS cert & config, then start background HTTPS server
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like "*win_fileserver.ps1*" } | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 300
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dstSrv -EnsureOnly
Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $dstSrv) -WindowStyle Hidden

Write-Host ""
Write-Host "[完成] 已安装「$menuTitle」右键菜单 + 局域网待发队列服务！" -ForegroundColor Green
Write-Host "  - 已连接 RDP 时：右键 -> 「$menuTitle」 直接走共享盘秒传"
Write-Host "  - 未连接 RDP 时：右键 -> 「$menuTitle」 自动入队，打开手机 MacDeck 即自动弹出接收"
Write-Host ""
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dstSrv -ShowToken
Write-Host ""
Write-Host "[首次配对] 在手机 MacDeck 首页点击该 Windows 主机卡片右侧的「文件夹」图标，粘贴上面的 Token 即可完成一次性配对。" -ForegroundColor Yellow
Write-Host "  (若 Windows 防火墙弹窗，请勾选「专用网络」并点击「允许访问」)"
Write-Host ""
