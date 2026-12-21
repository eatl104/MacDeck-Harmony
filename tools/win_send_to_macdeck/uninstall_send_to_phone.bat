@echo off
chcp 65001 >nul
setlocal

reg delete "HKCU\Software\Classes\*\shell\SendToMacDeck" /f >nul 2>&1
reg delete "HKCU\Software\Classes\Directory\shell\SendToMacDeck" /f >nul 2>&1

set "SENDTO_LNK=%APPDATA%\Microsoft\Windows\SendTo\发送到 MacDeck 手机.lnk"
if exist "%SENDTO_LNK%" del /F /Q "%SENDTO_LNK%" >nul 2>&1

set "INSTALL_DIR=%LOCALAPPDATA%\MacDeck"
if exist "%INSTALL_DIR%\send_to_macdeck.ps1" del /F /Q "%INSTALL_DIR%\send_to_macdeck.ps1" >nul 2>&1

echo.
echo [完成] 已卸载「发送到 MacDeck 手机」右键菜单。
echo.
pause
