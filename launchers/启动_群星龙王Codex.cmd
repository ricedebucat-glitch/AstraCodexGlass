@echo off
setlocal
start "" /b powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "%LOCALAPPDATA%\AstraCodexGlass\astra_tray.ps1"
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "%LOCALAPPDATA%\AstraCodexGlass\astra_pipe_host.ps1" -OuterLaunch
