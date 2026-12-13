[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$RootDir = $PSScriptRoot
$ConfigFile = Join-Path $RootDir 'config.json'
$HostScript = Join-Path $RootDir 'astra_pipe_host.ps1'
$StopWatchFlag = Join-Path $RootDir 'stop-watch.flag'
$PsExe = (Get-Command powershell.exe -ErrorAction Stop).Source

$created = $false
$mutex = [System.Threading.Mutex]::new($true, 'Local\AstraCodexGlass_Tray_v1', [ref]$created)
if (-not $created) {
  $mutex.Dispose()
  exit 0
}

function Read-AstraConfig {
  $def = [ordered]@{
    theme = 'day'
    enabled = $true
    surfaceAlpha = 0.04
    dayBrightness = 1.02
    dayFeatherStyle = 'whisper'
    sidebarAlpha = 0.48
    glassBlurPx = 0
    videoOpacity = 1
  }
  if (Test-Path -LiteralPath $ConfigFile -PathType Leaf) {
    try {
      $raw = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($k in @('theme','enabled','surfaceAlpha','dayBrightness','dayFeatherStyle','sidebarAlpha','glassBlurPx','videoOpacity')) {
        if ($null -ne $raw.$k) { $def[$k] = $raw.$k }
      }
    } catch {}
  }
  return $def
}

function Save-AstraConfig {
  param([hashtable]$Cfg)
  $json = $Cfg | ConvertTo-Json -Depth 4
  $tmp = "$ConfigFile.tmp"
  [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
  Move-Item -LiteralPath $tmp -Destination $ConfigFile -Force
  try {
    $syncScript = Join-Path $RootDir 'sync_codex_theme.ps1'
    if (Test-Path -LiteralPath $syncScript) {
      $m = if ($Cfg.enabled -eq $false) { 'restore' } elseif ($Cfg.theme -eq 'night') { 'night' } else { 'day' }
      & $syncScript -Mode $m
    }
  } catch {}
}

function Test-AstraMutex {
  param([string]$Name)
  $m = $null
  try {
    $m = [System.Threading.Mutex]::OpenExisting($Name)
    return $true
  } catch {
    return $false
  } finally {
    if ($null -ne $m) { $m.Dispose() }
  }
}

function New-AstraTrayIcon {
  $bmp = [System.Drawing.Bitmap]::new(32, 32)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  try {
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $bgBrush = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
      [System.Drawing.Rectangle]::new(2, 2, 28, 28),
      [System.Drawing.Color]::FromArgb(240, 245, 252, 255),
      [System.Drawing.Color]::FromArgb(245, 58, 92, 168),
      45
    )
    $g.FillEllipse($bgBrush, 2, 2, 28, 28)
    $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(230, 255, 255, 255), 2)
    $g.DrawEllipse($pen, 3, 3, 26, 26)
    $starBrush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
    $pts = @(
      [System.Drawing.PointF]::new(16, 6),
      [System.Drawing.PointF]::new(18.6, 13.4),
      [System.Drawing.PointF]::new(26, 16),
      [System.Drawing.PointF]::new(18.6, 18.6),
      [System.Drawing.PointF]::new(16, 26),
      [System.Drawing.PointF]::new(13.4, 18.6),
      [System.Drawing.PointF]::new(6, 16),
      [System.Drawing.PointF]::new(13.4, 13.4)
    )
    $g.FillPolygon($starBrush, $pts)
    $bgBrush.Dispose(); $pen.Dispose(); $starBrush.Dispose()
    $hIcon = $bmp.GetHicon()
    return [System.Drawing.Icon]::FromHandle($hIcon)
  } finally {
    $g.Dispose()
    $bmp.Dispose()
  }
}

$notify = $null
$icon = $null
try {
  $icon = New-AstraTrayIcon
  $notify = [System.Windows.Forms.NotifyIcon]::new()
  $notify.Icon = $icon
  $notify.Text = '《群星龙王》Codex 毛玻璃皮肤'
  $notify.Visible = $true

  $menu = [System.Windows.Forms.ContextMenuStrip]::new()
  $notify.ContextMenuStrip = $menu

  function Add-Item {
    param($Parent, [string]$Text, [scriptblock]$OnClick, [bool]$Checked = $false, [bool]$Enabled = $true)
    $it = [System.Windows.Forms.ToolStripMenuItem]::new($Text)
    $it.Checked = $Checked
    $it.Enabled = $Enabled
    if ($null -ne $OnClick) {
      $it.add_Click({
        try { & $OnClick } catch {
          [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '《群星龙王》Codex 毛玻璃', 'OK', 'Warning') | Out-Null
        }
      }.GetNewClosure())
    }
    [void]$Parent.Add($it)
    return $it
  }

  function Rebuild-Menu {
    $menu.Items.Clear()
    $cfg = Read-AstraConfig
    $watchOn = Test-AstraMutex -Name 'Local\AstraCodexGlass_WatchInPkg_v1'
    $sessOn = Test-AstraMutex -Name 'Local\AstraCodexGlass_ActiveSession_v1'
    $themeLabel = if ($cfg.theme -eq 'night') { '黑龙王 · 夜(60fps)' } else { '白龙王 · 昼(60fps)' }
    $stateLabel = if (-not $cfg.enabled) { '已暂停' } elseif ($sessOn -or $watchOn) { '已连接' } else { '待启动' }
    $null = Add-Item $menu.Items "《群星龙王》[$stateLabel] · $themeLabel" $null $false $false
    [void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new())

    $null = Add-Item $menu.Items '启动毛玻璃 Codex' {
      Start-Process -FilePath $PsExe -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File `"$HostScript`" -OuterLaunch" -WindowStyle Hidden | Out-Null
    }

    [void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new())

    $null = Add-Item $menu.Items '切换到：白龙王 · 昼（自动浅色模式）' {
      $c = Read-AstraConfig; $c.theme = 'day'; $c.enabled = $true; Save-AstraConfig $c
      $notify.ShowBalloonTip(1800, '《群星龙王》', '已热切换到：白龙王 · 昼（已自动同步浅色模式）', 'Info')
    } ($cfg.theme -eq 'day' -and $cfg.enabled)

    $null = Add-Item $menu.Items '切换到：黑龙王 · 夜（自动深色模式）' {
      $c = Read-AstraConfig; $c.theme = 'night'; $c.enabled = $true; Save-AstraConfig $c
      $notify.ShowBalloonTip(1800, '《群星龙王》', '已热切换到：黑龙王 · 夜（已自动同步深色模式）', 'Info')
    } ($cfg.theme -eq 'night' -and $cfg.enabled)

    $dayFeatherMenu = [System.Windows.Forms.ToolStripMenuItem]::new('白天羽化范围与强度（实时）')
    foreach ($df in @(
      @{ Label = '双段羽化 · 右清左隐 (推荐)'; V = 'whisper' },
      @{ Label = '右侧纯白画廊 · 左半纯留白'; V = 'gallery' },
      @{ Label = '全画布轻羽化 · 星门更清晰'; V = 'soft' },
      @{ Label = '极轻边缘羽化 · 全幅展示'; V = 'minimal' }
    )) {
      $dfv = $df.V
      $isCur = ("$($cfg.dayFeatherStyle)" -eq $dfv)
      $null = Add-Item $dayFeatherMenu.DropDownItems $df.Label {
        $c = Read-AstraConfig; $c.dayFeatherStyle = $dfv; $c.theme = 'day'; $c.enabled = $true; Save-AstraConfig $c
      } $isCur
    }
    [void]$menu.Items.Add($dayFeatherMenu)

    $dayBrightMenu = [System.Windows.Forms.ToolStripMenuItem]::new('白龙王画廊亮度档位（实时）')
    foreach ($db in @(
      @{ Label = '清透画廊 (1.02 · 推荐)'; V = 1.02 },
      @{ Label = '轻盈高调 (1.08)'; V = 1.08 },
      @{ Label = '柔和克制 (0.94)'; V = 0.94 },
      @{ Label = '沉静微暗 (0.86)'; V = 0.86 }
    )) {
      $dbv = $db.V
      $isCur = ([math]::Abs([double]$cfg.dayBrightness - [double]$dbv) -lt 0.03)
      $null = Add-Item $dayBrightMenu.DropDownItems $db.Label {
        $c = Read-AstraConfig; $c.dayBrightness = $dbv; $c.theme = 'day'; $c.enabled = $true; Save-AstraConfig $c
      } $isCur
    }
    [void]$menu.Items.Add($dayBrightMenu)

    $alphaMenu = [System.Windows.Forms.ToolStripMenuItem]::new('主画布柔光遮罩浓度（实时）')
    foreach ($preset in @(
      @{ Label = '极透 · 原画质感 (4%)'; S = 0.04; B = 0.48 },
      @{ Label = '无缝融合 · 推荐 (8%)'; S = 0.08; B = 0.48 },
      @{ Label = '柔雾 · 长文阅读 (22%)'; S = 0.22; B = 0.48 },
      @{ Label = '深雾 · 高对比代码 (40%)'; S = 0.40; B = 0.48 }
    )) {
      $psS = $preset.S; $psB = $preset.B
      $isCur = [math]::Abs([double]$cfg.surfaceAlpha - $psS) -lt 0.025
      $null = Add-Item $alphaMenu.DropDownItems $preset.Label {
        $c = Read-AstraConfig; $c.surfaceAlpha = $psS; $c.sidebarAlpha = $psB; $c.enabled = $true; Save-AstraConfig $c
      } $isCur
    }
    [void]$menu.Items.Add($alphaMenu)

    $blurMenu = [System.Windows.Forms.ToolStripMenuItem]::new('主画布背景柔焦（实时）')
    foreach ($bp in @(
      @{ Label = '原画锐利 · 低占用 (0px · 推荐)'; V = 0 },
      @{ Label = '极轻空气感 (0.6px)'; V = 0.6 },
      @{ Label = '轻柔景深 (2px)'; V = 2 },
      @{ Label = '氛围磨砂 (6px)'; V = 6 }
    )) {
      $bv = $bp.V
      $isCur = ([math]::Abs([double]$cfg.glassBlurPx - [double]$bv) -lt 0.2)
      $null = Add-Item $blurMenu.DropDownItems $bp.Label {
        $c = Read-AstraConfig; $c.glassBlurPx = $bv; Save-AstraConfig $c
      } $isCur
    }
    [void]$menu.Items.Add($blurMenu)

    $pauseText = if ($cfg.enabled) { '临时暂停皮肤（还原原生观感）' } else { '恢复《群星龙王》毛玻璃皮肤' }
    $null = Add-Item $menu.Items $pauseText {
      $c = Read-AstraConfig; $c.enabled = (-not $c.enabled); Save-AstraConfig $c
    }

    [void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new())

    $null = Add-Item $menu.Items '点官方 Codex 图标自动带皮肤（原生守护）' {
      if (Test-AstraMutex -Name 'Local\AstraCodexGlass_WatchInPkg_v1') {
        Set-Content -LiteralPath $StopWatchFlag -Value 'stop' -Encoding UTF8
        $notify.ShowBalloonTip(2200, '《群星龙王》', '已关闭原生图标自动守护。', 'Info')
      } else {
        Remove-Item -LiteralPath $StopWatchFlag -Force -ErrorAction SilentlyContinue
        Start-Process -FilePath $PsExe -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File `"$HostScript`" -OuterWatch" -WindowStyle Hidden | Out-Null
        $notify.ShowBalloonTip(2500, '《群星龙王》', '已开启原生守护：完全退出 Codex 后直接点官方图标即可自动生效！', 'Info')
      }
    } $watchOn

    [void]$menu.Items.Add([System.Windows.Forms.ToolStripSeparator]::new())

    $null = Add-Item $menu.Items '退出托盘' {
      $notify.Visible = $false
      [System.Windows.Forms.Application]::Exit()
    }
  }

  $menu.add_Opening({ Rebuild-Menu })
  $notify.add_DoubleClick({
    $notify.ShowBalloonTip(2800, '《群星龙王》Codex 毛玻璃', '请右键点击托盘图标：热切白龙王/黑龙王、调毛玻璃透明度或开关原生守护。', 'Info')
  })

  [System.Windows.Forms.Application]::Run()
} finally {
  if ($null -ne $notify) { $notify.Visible = $false; $notify.Dispose() }
  if ($null -ne $icon) { $icon.Dispose() }
  try { $mutex.ReleaseMutex() } catch {}
  $mutex.Dispose()
}
