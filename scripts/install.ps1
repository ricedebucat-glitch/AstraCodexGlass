<#
  AstraCodexGlass · 一键安装
  把 src/ media/ 复制到 %LOCALAPPDATA%\AstraCodexGlass，解除下载标记，按需创建配置与桌面快捷方式。
  不修改系统 ExecutionPolicy，不触碰 WindowsApps / app.asar。
#>
[CmdletBinding()]
param([switch]$NoShortcut)
$ErrorActionPreference = 'Stop'

function Say([string]$m,[string]$c='Gray'){ Write-Host $m -ForegroundColor $c }

Say '====================================' 'Cyan'
Say ' AstraCodexGlass 安装程序' 'Cyan'
Say '====================================' 'Cyan'

# 1) 系统与目标检查
$os = [System.Environment]::OSVersion.Version
if ($os.Major -lt 10) { throw "仅支持 Windows 10/11（当前 $($os)）。" }
Say "[1/6] 系统检查通过：Windows $($os.Major).$($os.Minor)" 'Green'

$pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue |
       Where-Object { $_.SignatureKind -eq 'Store' } | Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $pkg) {
  Say '[x] 未检测到 Microsoft Store 版 OpenAI Codex Desktop。' 'Red'
  Say '    请先从 Microsoft Store 安装 “Codex”，再运行本安装程序。' 'Yellow'
  exit 1
}
Say "[2/6] 已检测到 Codex v$($pkg.Version)（$($pkg.PackageFamilyName)）" 'Green'

# 2) 复制文件
$src  = Join-Path $PSScriptRoot '..\src'
$src  = (Resolve-Path $src).Path
$media= (Resolve-Path (Join-Path $PSScriptRoot '..\media')).Path
$dest = Join-Path $env:LOCALAPPDATA 'AstraCodexGlass'
New-Item -ItemType Directory -Force -Path $dest, (Join-Path $dest 'media') | Out-Null

Copy-Item -Path (Join-Path $src '*') -Destination $dest -Force
Copy-Item -Path (Join-Path $media '*') -Destination (Join-Path $dest 'media') -Force
Say "[3/6] 已复制到 $dest" 'Green'

# 3) 解除 MOTW 下载标记（只动本目录，不改系统策略）
Get-ChildItem -Path $dest -Filter *.ps1 -Recurse | ForEach-Object {
  try { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue } catch {}
}
Say '[4/6] 已解除 .ps1 的 Internet 下载标记（未修改系统 ExecutionPolicy）' 'Green'

# 4) 首次安装生成 config.json，老用户不覆盖
$cfg = Join-Path $dest 'config.json'
if (-not (Test-Path -LiteralPath $cfg)) {
  Copy-Item -LiteralPath (Join-Path $dest 'config.default.json') -Destination $cfg -Force
  Say '[5/6] 已生成默认 config.json' 'Green'
} else {
  Say '[5/6] 检测到已有 config.json，保留你的个性化设置' 'Green'
}

# 5) 可选：桌面快捷方式
if (-not $NoShortcut) {
  try {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnk = Join-Path $desktop '启动 群星龙王 Codex.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $s = $ws.CreateShortcut($lnk)
    $s.TargetPath = (Join-Path $PSScriptRoot '..\launchers\启动_群星龙王Codex.cmd')
    $s.TargetPath = (Resolve-Path $s.TargetPath).Path
    $s.WorkingDirectory = Split-Path $s.TargetPath
    $s.Description = 'AstraCodexGlass - 群星龙王 Codex 动态皮肤'
    $s.Save()
    Say "[6/6] 已创建桌面快捷方式：$lnk" 'Green'
  } catch { Say "[6/6] 桌面快捷方式创建失败（可忽略）：$($_.Exception.Message)" 'Yellow' }
} else { Say '[6/6] 跳过快捷方式（-NoShortcut）' 'DarkGray' }

Say ''
Say '安装完成。下一步：' 'Cyan'
Say '  1) 双击桌面「启动 群星龙王 Codex」，或运行 launchers\启动_群星龙王Codex.cmd' 'White'
Say '  2) 右下角托盘图标右键：昼夜切换 / 4 档白天羽化 / 亮度 / 柔光 / 柔焦 / 暂停 / 还原' 'White'
Say '  3) 想换壁纸：覆盖 %LOCALAPPDATA%\AstraCodexGlass\media\day.mp4 或 night.mp4 后重启即可' 'White'
Say '     建议 1080p 60fps H.264、单条 < 10 MB（走内存管道推流，越小越顺）' 'DarkGray'
