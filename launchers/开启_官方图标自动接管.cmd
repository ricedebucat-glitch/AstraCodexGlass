@echo off
setlocal
start "" /b powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "%LOCALAPPDATA%\AstraCodexGlass\astra_tray.ps1"
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "%LOCALAPPDATA%\AstraCodexGlass\astra_pipe_host.ps1" -OuterWatch
echo Native Codex icon auto-glass watcher is now running in the background.
echo Fully exit Codex from system tray once, then click the official Codex icon normally!
timeout /t 4 >nul
