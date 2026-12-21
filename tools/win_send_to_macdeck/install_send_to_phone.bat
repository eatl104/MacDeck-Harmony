@echo off
chcp 65001 >nul
setlocal

set "INSTALL_DIR=%LOCALAPPDATA%\MacDeck"
if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%"

copy /Y "%~dp0send_to_macdeck.ps1" "%INSTALL_DIR%\send_to_macdeck.ps1" >nul

set "PS_CMD=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%INSTALL_DIR%\send_to_macdeck.ps1\" \"%%1\""

:: 1. Register right-click menu on any file (HKCU, no Admin needed)
reg add "HKCU\Software\Classes\*\shell\SendToMacDeck" /ve /d "发送到 MacDeck 手机" /f >nul
reg add "HKCU\Software\Classes\*\shell\SendToMacDeck" /v "Icon" /d "shell32.dll,259" /f >nul
reg add "HKCU\Software\Classes\*\shell\SendToMacDeck\command" /ve /d "%PS_CMD%" /f >nul

:: 2. Register right-click menu on any folder (auto-zips)
reg add "HKCU\Software\Classes\Directory\shell\SendToMacDeck" /ve /d "发送到 MacDeck 手机" /f >nul
reg add "HKCU\Software\Classes\Directory\shell\SendToMacDeck" /v "Icon" /d "shell32.dll,259" /f >nul
reg add "HKCU\Software\Classes\Directory\shell\SendToMacDeck\command" /ve /d "%PS_CMD%" /f >nul

:: 3. Also add to "发送到 (Send To)" menu for multi-file selection support
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$s = (New-Object -COM WScript.Shell).CreateShortcut([Environment]::GetFolderPath('SendTo') + '\发送到 MacDeck 手机.lnk');" ^
  "$s.TargetPath = 'powershell.exe';" ^
  "$s.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $env:LOCALAPPDATA + '\MacDeck\send_to_macdeck.ps1""';" ^
  "$s.IconLocation = 'shell32.dll,259';" ^
  "$s.Save()"

echo.
echo [完成] 已安装「发送到 MacDeck 手机」右键菜单！
echo   - 单文件/文件夹：直接右键 -^> 「发送到 MacDeck 手机」
echo   - 多选文件：右键 -^> 发送到 -^> 「发送到 MacDeck 手机」
echo.
pause
