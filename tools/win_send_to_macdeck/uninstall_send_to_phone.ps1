$ErrorActionPreference = "SilentlyContinue"
$menuTitle = "发送到 MacDeck 手机"

Remove-Item -Path "HKCU:\Software\Classes\*\shell\SendToMacDeck" -Recurse -Force
Remove-Item -Path "HKCU:\Software\Classes\Directory\shell\SendToMacDeck" -Recurse -Force
Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "MacDeckFileServer" -Force

# Stop running background win_fileserver.ps1
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*win_fileserver.ps1*" } | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force
}

$lnkPath = Join-Path ([Environment]::GetFolderPath("SendTo")) "$menuTitle.lnk"
if (Test-Path -LiteralPath $lnkPath) { Remove-Item -LiteralPath $lnkPath -Force }

$installDir = Join-Path $env:LOCALAPPDATA "MacDeck"
if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }

Write-Host ""
Write-Host "[完成] 已卸载「$menuTitle」右键菜单与后台文件服务。" -ForegroundColor Yellow
Write-Host ""
