@echo off
setlocal
echo stop > "%LOCALAPPDATA%\AstraCodexGlass\stop-watch.flag"
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%LOCALAPPDATA%\AstraCodexGlass\sync_codex_theme.ps1" -Mode restore
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -Command "$me = $PID; Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $me -and $_.Name -eq 'powershell.exe' -and ($_.CommandLine -like '*AstraCodexGlass*astra_tray*' -or $_.CommandLine -like '*AstraCodexGlass*astra_pipe_host*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
echo AstraCodexGlass background tray and watcher stopped. Official Codex is completely untouched.
timeout /t 3 >nul
