$ErrorActionPreference = "Stop"
$menuTitle = "发送到 MacDeck 手机"
$installDir = Join-Path $env:LOCALAPPDATA "MacDeck"
New-Item -ItemType Directory -Path $installDir -Force | Out-Null

$srcScript = Join-Path $PSScriptRoot "send_to_macdeck.ps1"
$dstScript = Join-Path $installDir "send_to_macdeck.ps1"
Copy-Item -LiteralPath $srcScript -Destination $dstScript -Force

$psCmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $dstScript + '" "%1"'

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
$sc.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $dstScript + '"'
$sc.IconLocation = "shell32.dll,259"
$sc.Save()

Write-Host ""
Write-Host "[完成] 已安装「$menuTitle」右键菜单！" -ForegroundColor Green
Write-Host "  - 单文件/文件夹：右键 -> 「$menuTitle」"
Write-Host "  - 多选文件：右键 -> 发送到 -> 「$menuTitle」"
Write-Host ""
