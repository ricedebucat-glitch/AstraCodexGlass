<#
  AstraCodexGlass · 一键卸载
  停止托盘与守护、还原 Codex 原生主题、清理 %LOCALAPPDATA%\AstraCodexGlass。
  不会卸载 Codex 本体，也不会动你的聊天记录与登录态。
#>
[CmdletBinding()]
param([switch]$KeepConfig)
$ErrorActionPreference = 'Continue'
$dest = Join-Path $env:LOCALAPPDATA 'AstraCodexGlass'

Write-Host '停止皮肤进程…' -ForegroundColor Cyan
$flag = Join-Path $dest 'stop-watch.flag'
if (Test-Path -LiteralPath $dest) { try { 'stop' | Set-Content -LiteralPath $flag -Encoding ASCII } catch {} }
$sync = Join-Path $dest 'sync_codex_theme.ps1'
if (Test-Path -LiteralPath $sync) {
  try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sync -Mode restore | Out-Null } catch {}
}
$me = $PID
Get-CimInstance Win32_Process | Where-Object {
  $_.ProcessId -ne $me -and $_.Name -eq 'powershell.exe' -and
  ($_.CommandLine -like '*AstraCodexGlass*astra_tray*' -or $_.CommandLine -like '*AstraCodexGlass*astra_pipe_host*')
} | ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {} }
Start-Sleep -Seconds 1

if ($KeepConfig) {
  Write-Host '保留配置，仅删除程序与媒体…' -ForegroundColor Yellow
  Get-ChildItem -LiteralPath $dest -Exclude 'config.json' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} else {
  Write-Host '删除安装目录…' -ForegroundColor Yellow
  Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
}

$desktop = [Environment]::GetFolderPath('Desktop')
$lnk = Join-Path $desktop '启动 群星龙王 Codex.lnk'
if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }

Write-Host '已卸载。Codex 本体、登录态与聊天记录未受影响。' -ForegroundColor Green
