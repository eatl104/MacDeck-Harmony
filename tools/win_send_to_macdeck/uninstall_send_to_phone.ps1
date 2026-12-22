$ErrorActionPreference = "SilentlyContinue"
$menuTitle = "发送到 MacDeck 手机"

Remove-Item -Path "HKCU:\Software\Classes\*\shell\SendToMacDeck" -Recurse -Force
Remove-Item -Path "HKCU:\Software\Classes\Directory\shell\SendToMacDeck" -Recurse -Force

$lnkPath = Join-Path ([Environment]::GetFolderPath("SendTo")) "$menuTitle.lnk"
if (Test-Path -LiteralPath $lnkPath) { Remove-Item -LiteralPath $lnkPath -Force }

$dstScript = Join-Path (Join-Path $env:LOCALAPPDATA "MacDeck") "send_to_macdeck.ps1"
if (Test-Path -LiteralPath $dstScript) { Remove-Item -LiteralPath $dstScript -Force }

Write-Host ""
Write-Host "[完成] 已卸载「$menuTitle」右键菜单。" -ForegroundColor Yellow
Write-Host ""
