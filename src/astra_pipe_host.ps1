[CmdletBinding()]
param(
  [switch]$OuterLaunch,
  [switch]$OuterWatch,
  [switch]$InnerLaunch,
  [switch]$InnerWatch,
  [string]$CodexExe,
  [switch]$AutoRestart,
  [string]$CapturePath,
  [int]$CaptureDelayMs = 6000,
  [switch]$StopAfterCapture
)

$ErrorActionPreference = 'Stop'
$RootDir = $PSScriptRoot
$LogFile = Join-Path $RootDir 'host.log'
$ConfigFile = Join-Path $RootDir 'config.json'
$CssFile = Join-Path $RootDir 'astra-glass.css'
$BootFile = Join-Path $RootDir 'astra-bootstrap.js'
$MediaDir = Join-Path $RootDir 'media'
$StopWatchFlag = Join-Path $RootDir 'stop-watch.flag'

function Write-AstraLog {
  param([string]$Msg)
  try {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') [$PID] $Msg"
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
  } catch {}
}

function Get-CodexPackageInfo {
  $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop |
    Where-Object { $_.SignatureKind -eq 'Store' -and -not $_.IsDevelopmentMode } |
    Sort-Object Version -Descending |
    Select-Object -First 1
  if ($null -eq $pkg) { throw '未检测到 Microsoft Store 版 OpenAI.Codex。' }
  $manifest = Get-AppxPackageManifest -Package $pkg -ErrorAction Stop
  $app = @($manifest.Package.Applications.Application | Where-Object {
    "$($_.Executable)".Replace('/', '\') -ieq 'app\ChatGPT.exe'
  }) | Select-Object -First 1
  if ($null -eq $app) { throw '无法从 OpenAI.Codex 清单解析主程序。' }
  $exe = Join-Path $pkg.InstallLocation 'app\ChatGPT.exe'
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "未找到 Codex 主程序：$exe" }
  return [pscustomobject]@{
    Family = "$($pkg.PackageFamilyName)"
    AppId = "$($app.Id)"
    Version = "$($pkg.Version)"
    Executable = $exe
  }
}

function Test-NamedMutexExists {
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

function Stop-PlainCodex {
  param([string]$Executable)
  $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'ChatGPT.exe'" -ErrorAction SilentlyContinue)
  if ($procs.Count -eq 0) { return }
  foreach ($p in $procs) {
    try { [void](Get-Process -Id $p.ProcessId -ErrorAction Stop).CloseMainWindow() } catch {}
  }
  $deadline = (Get-Date).AddSeconds(6)
  while ((Get-Process ChatGPT -ErrorAction SilentlyContinue).Count -gt 0 -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 200
  }
  Get-Process ChatGPT -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 400
}

function Initialize-AstraPipeEngine {
  if ('AstraCodex.PipeEngine' -as [type]) { return }
  $csharp = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

namespace AstraCodex
{
    public static class PipeEngine
    {
        private static readonly JavaScriptSerializer Ser = new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };

        private static void Log(string logPath, string msg)
        {
            if (string.IsNullOrEmpty(logPath)) return;
            try
            {
                File.AppendAllText(logPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " [CS] " + msg + Environment.NewLine, Encoding.UTF8);
            }
            catch { }
        }

        private static string ReadUtf8(string path)
        {
            return File.Exists(path) ? File.ReadAllText(path, Encoding.UTF8) : "";
        }

        private static Dictionary<string, object> LoadConfig(string configPath)
        {
            var def = new Dictionary<string, object>
            {
                { "theme", "night" },
                { "enabled", true },
                { "surfaceAlpha", 0.06 },
                { "dayBrightness", 1.02 },
                { "dayFeatherStyle", "whisper" },
                { "sidebarAlpha", 0.48 },
                { "glassBlurPx", 0.0 },
                { "videoOpacity", 1.0 }
            };
            try
            {
                if (File.Exists(configPath))
                {
                    var parsed = Ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(configPath, Encoding.UTF8));
                    if (parsed != null)
                    {
                        foreach (var kv in parsed) def[kv.Key] = kv.Value;
                    }
                }
            }
            catch { }
            return def;
        }

        private static string GetThemeId(Dictionary<string, object> cfg)
        {
            object v;
            string t = (cfg != null && cfg.TryGetValue("theme", out v) && v != null) ? Convert.ToString(v) : "day";
            return (t == "night") ? "night" : "day";
        }

        public static int LaunchAndServe(
            string codexExe,
            string bootPath,
            string cssPath,
            string configPath,
            string mediaDir,
            string logPath,
            string capturePath,
            int captureDelayMs,
            bool stopAfterCapture)
        {
            var sa = new SECURITY_ATTRIBUTES { nLength = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES)), bInheritHandle = true };
            IntPtr childRead, parentWrite, parentRead, childWrite;
            if (!CreatePipe(out childRead, out parentWrite, ref sa, 262144))
            {
                Log(logPath, "CreatePipe #1 failed: " + Marshal.GetLastWin32Error());
                return -1;
            }
            if (!CreatePipe(out parentRead, out childWrite, ref sa, 262144))
            {
                Log(logPath, "CreatePipe #2 failed: " + Marshal.GetLastWin32Error());
                CloseHandle(childRead); CloseHandle(parentWrite);
                return -1;
            }

            SetHandleInformation(parentWrite, HANDLE_FLAG_INHERIT, 0);
            SetHandleInformation(parentRead, HANDLE_FLAG_INHERIT, 0);

            string extraArgs = string.Format("--remote-debugging-pipe --remote-debugging-io-pipes={0},{1}", childRead.ToInt64(), childWrite.ToInt64());
            string cmdLine = "\"" + codexExe + "\" " + extraArgs;
            IntPtr[] inheritList = new[] { childRead, childWrite };
            PROCESS_INFORMATION pi;
            bool ok = StartProcessWithHandles(codexExe, cmdLine, inheritList, out pi);

            CloseHandle(childRead);
            CloseHandle(childWrite);

            if (!ok)
            {
                int err = Marshal.GetLastWin32Error();
                Log(logPath, "CreateProcessW failed: " + err + " cmd=" + cmdLine);
                CloseHandle(parentRead);
                CloseHandle(parentWrite);
                return -1;
            }

            CloseHandle(pi.hThread);
            int childPid = (int)pi.dwProcessId;
            IntPtr hProc = pi.hProcess;
            Log(logPath, "Launched Codex PID=" + childPid + " via pipe (native profile)");

            try
            {
                using (var readStream = new FileStream(new SafeFileHandle(parentRead, true), FileAccess.Read, 16384, false))
                using (var writeStream = new FileStream(new SafeFileHandle(parentWrite, true), FileAccess.Write, 16384, false))
                {
                    ServeCdpSession(readStream, writeStream, hProc, bootPath, cssPath, configPath, mediaDir, logPath, capturePath, captureDelayMs, stopAfterCapture);
                }
            }
            catch (Exception ex)
            {
                Log(logPath, "Session error: " + ex.ToString());
            }
            finally
            {
                CloseHandle(hProc);
            }
            return childPid;
        }

        private static void ServeCdpSession(
            Stream readStream,
            Stream writeStream,
            IntPtr hProc,
            string bootPath,
            string cssPath,
            string configPath,
            string mediaDir,
            string logPath,
            string capturePath,
            int captureDelayMs,
            bool stopAfterCapture)
        {
            int nextId = 1;
            var writeQueue = new Queue<byte[]>();
            var writeSignal = new AutoResetEvent(false);
            bool stopAll = false;

            var videoChunksCache = new Dictionary<string, List<string>>();
            Func<string, List<string>> getVideoChunks = (themeId) =>
            {
                lock (videoChunksCache)
                {
                    List<string> cached;
                    if (videoChunksCache.TryGetValue(themeId, out cached)) return cached;
                    string path = Path.Combine(mediaDir, themeId + ".mp4");
                    if (!File.Exists(path)) return null;
                    byte[] bytes = File.ReadAllBytes(path);
                    var chunks = new List<string>();
                    const int chunkBytes = 196608; // 192 KB (multiple of 3 -> clean base64)
                    for (int off = 0; off < bytes.Length; off += chunkBytes)
                    {
                        int len = Math.Min(chunkBytes, bytes.Length - off);
                        chunks.Add(Convert.ToBase64String(bytes, off, len));
                    }
                    videoChunksCache[themeId] = chunks;
                    Log(logPath, "Cached video " + themeId + ".mp4 (" + bytes.Length + " B, " + chunks.Count + " chunks)");
                    return chunks;
                }
            };

            Thread writerThread = new Thread(() =>
            {
                try
                {
                    while (true)
                    {
                        byte[] next = null;
                        lock (writeQueue)
                        {
                            if (writeQueue.Count > 0) next = writeQueue.Dequeue();
                            else if (stopAll) return;
                        }
                        if (next != null)
                        {
                            writeStream.Write(next, 0, next.Length);
                            writeStream.WriteByte(0);
                            writeStream.Flush();
                        }
                        else
                        {
                            writeSignal.WaitOne(80);
                        }
                    }
                }
                catch { }
            });
            writerThread.IsBackground = true;
            writerThread.Start();

            Func<string, object, string, int> send = (method, parms, sessionId) =>
            {
                int id = Interlocked.Increment(ref nextId);
                var msg = new Dictionary<string, object>();
                msg["id"] = id;
                msg["method"] = method;
                if (parms != null) msg["params"] = parms;
                if (!string.IsNullOrEmpty(sessionId)) msg["sessionId"] = sessionId;
                byte[] payload = Encoding.UTF8.GetBytes(Ser.Serialize(msg));
                lock (writeQueue) { writeQueue.Enqueue(payload); }
                writeSignal.Set();
                return id;
            };

            var sessionLock = new object();
            var pageSessions = new Dictionary<string, HashSet<string>>(); // sessionId -> streamed themes
            var primarySessionId = "";

            Func<string> buildBootBundle = () =>
            {
                string bootJs = ReadUtf8(bootPath);
                string css = ReadUtf8(cssPath);
                var cfg = LoadConfig(configPath);
                return bootJs + "\n;window.__astraSetCss(" + Ser.Serialize(css) + ");\n;window.__astraApplyConfig(" + Ser.Serialize(cfg) + ");";
            };

            Action<string, bool> injectIntoSession = (sid, forceStream) =>
            {
                var cfg = LoadConfig(configPath);
                string themeId = GetThemeId(cfg);
                bool enabled = true;
                object enObj;
                if (cfg.TryGetValue("enabled", out enObj) && enObj is bool) enabled = (bool)enObj;

                // Sync Chromium native prefers-color-scheme with Day (light) / Night (dark) / Paused (OS default)
                var features = enabled
                    ? new object[] { new Dictionary<string, object> { { "name", "prefers-color-scheme" }, { "value", themeId == "night" ? "dark" : "light" } } }
                    : new object[0];
                send("Emulation.setEmulatedMedia", new Dictionary<string, object> { { "features", features } }, sid);

                string bundle = buildBootBundle();
                send("Runtime.evaluate", new Dictionary<string, object> { { "expression", bundle }, { "silent", true } }, sid);

                bool needStream = false;
                lock (sessionLock)
                {
                    HashSet<string> streamed;
                    if (!pageSessions.TryGetValue(sid, out streamed))
                    {
                        streamed = new HashSet<string>();
                        pageSessions[sid] = streamed;
                    }
                    // Stream MP4 bytes ONLY to primary visible workspace session (avoid decoding 4 hidden windows simultaneously!)
                    bool isPrimary = string.IsNullOrEmpty(primarySessionId) || sid == primarySessionId;
                    if (enabled && isPrimary && (forceStream || !streamed.Contains(themeId)))
                    {
                        needStream = true;
                        streamed.Add(themeId);
                    }
                }

                if (needStream)
                {
                    var chunks = getVideoChunks(themeId);
                    if (chunks != null && chunks.Count > 0)
                    {
                        send("Runtime.evaluate", new Dictionary<string, object> { { "expression", "window.__astraBeginVideo(" + Ser.Serialize(themeId) + ");" }, { "silent", true } }, sid);
                        for (int i = 0; i < chunks.Count; i++)
                        {
                            send("Runtime.evaluate", new Dictionary<string, object> { { "expression", "window.__astraPushVideoChunk(" + Ser.Serialize(themeId) + "," + Ser.Serialize(chunks[i]) + ");" }, { "silent", true } }, sid);
                        }
                        send("Runtime.evaluate", new Dictionary<string, object> { { "expression", "window.__astraCommitVideo(" + Ser.Serialize(themeId) + ");" }, { "silent", true } }, sid);
                        Log(logPath, "Streamed " + themeId + " to session " + sid);
                    }
                }
            };

            // Config hot-reload thread (live Day/Night/Opacity/Blur/CSS/JS)
            DateTime lastCfgWrite = File.Exists(configPath) ? File.GetLastWriteTimeUtc(configPath) : DateTime.MinValue;
            DateTime lastCssWrite = File.Exists(cssPath) ? File.GetLastWriteTimeUtc(cssPath) : DateTime.MinValue;
            DateTime lastBootWrite = File.Exists(bootPath) ? File.GetLastWriteTimeUtc(bootPath) : DateTime.MinValue;
            Thread watcherThread = new Thread(() =>
            {
                while (!stopAll)
                {
                    try
                    {
                        Thread.Sleep(300);
                        if (stopAll) break;
                        DateTime cw = File.Exists(configPath) ? File.GetLastWriteTimeUtc(configPath) : DateTime.MinValue;
                        DateTime sw = File.Exists(cssPath) ? File.GetLastWriteTimeUtc(cssPath) : DateTime.MinValue;
                        DateTime bw = File.Exists(bootPath) ? File.GetLastWriteTimeUtc(bootPath) : DateTime.MinValue;
                        if (cw != lastCfgWrite || sw != lastCssWrite || bw != lastBootWrite)
                        {
                            lastCfgWrite = cw;
                            lastCssWrite = sw;
                            lastBootWrite = bw;
                            List<string> sids;
                            lock (sessionLock) { sids = new List<string>(pageSessions.Keys); }
                            foreach (string sid in sids)
                            {
                                injectIntoSession(sid, false);
                            }
                            Log(logPath, "Hot-reloaded config/CSS/JS across " + sids.Count + " session(s)");
                        }
                    }
                    catch { }
                }
            });
            watcherThread.IsBackground = true;
            watcherThread.Start();

            int captureMsgId = -1;
            int statusMsgId = -1;
            bool captureScheduled = false;

            send("Target.setDiscoverTargets", new Dictionary<string, object> { { "discover", true } }, null);
            send("Target.setAutoAttach", new Dictionary<string, object>
            {
                { "autoAttach", true },
                { "waitForDebuggerOnStart", false },
                { "flatten", true }
            }, null);

            // Poll Target.getTargets once at 3s in case Electron already created targets before setDiscoverTargets
            Thread pollTargetsThread = new Thread(() =>
            {
                try
                {
                    Thread.Sleep(3500);
                    bool anyPage;
                    lock (sessionLock) { anyPage = pageSessions.Count > 0; }
                    if (!stopAll && !anyPage)
                    {
                        Log(logPath, "Polling Target.getTargets at 3.5s");
                        send("Target.getTargets", new Dictionary<string, object>(), null);
                    }
                }
                catch { }
            });
            pollTargetsThread.IsBackground = true;
            pollTargetsThread.Start();

            var buf = new MemoryStream();
            byte[] chunk = new byte[16384];
            int rawMsgCount = 0;

            try
            {
                while (true)
                {
                    int n = readStream.Read(chunk, 0, chunk.Length);
                    if (n <= 0)
                    {
                        Log(logPath, "Pipe EOF reached (n=" + n + ", msgs=" + rawMsgCount + ")");
                        break;
                    }

                    for (int i = 0; i < n; i++)
                    {
                        if (chunk[i] == 0)
                        {
                            string raw = Encoding.UTF8.GetString(buf.ToArray());
                            buf.SetLength(0);
                            if (string.IsNullOrWhiteSpace(raw)) continue;
                            rawMsgCount++;
                            if (rawMsgCount <= 5)
                            {
                                Log(logPath, "RX#" + rawMsgCount + ": " + (raw.Length > 180 ? raw.Substring(0, 180) : raw));
                            }

                            try
                            {
                                var obj = Ser.Deserialize<Dictionary<string, object>>(raw);
                                if (obj == null) continue;

                                if (obj.ContainsKey("id"))
                                {
                                    int rid = Convert.ToInt32(obj["id"]);
                                    if (rid == statusMsgId && obj.ContainsKey("result"))
                                    {
                                        Log(logPath, "STATUS=" + Ser.Serialize(obj["result"]));
                                    }
                                    else if (rid == captureMsgId && obj.ContainsKey("result") && !string.IsNullOrEmpty(capturePath))
                                    {
                                        var res = obj["result"] as Dictionary<string, object>;
                                        if (res != null && res.ContainsKey("data"))
                                        {
                                            byte[] png = Convert.FromBase64String(Convert.ToString(res["data"]));
                                            File.WriteAllBytes(capturePath, png);
                                            Log(logPath, "Saved screenshot " + capturePath + " (" + png.Length + " B)");
                                            if (stopAfterCapture)
                                            {
                                                send("Browser.close", new Dictionary<string, object>(), null);
                                                Thread.Sleep(600);
                                                return;
                                            }
                                        }
                                    }
                                }

                                object mObj;
                                if (!obj.TryGetValue("method", out mObj)) continue;
                                string method = Convert.ToString(mObj);

                                if (method == "Target.targetCreated" || method == "Target.targetInfoChanged")
                                {
                                    var prm = obj.ContainsKey("params") ? obj["params"] as Dictionary<string, object> : null;
                                    var ti = prm != null && prm.ContainsKey("targetInfo") ? prm["targetInfo"] as Dictionary<string, object> : null;
                                    if (ti != null)
                                    {
                                        string ttype = ti.ContainsKey("type") ? Convert.ToString(ti["type"]) : "";
                                        string tid = ti.ContainsKey("targetId") ? Convert.ToString(ti["targetId"]) : "";
                                        if ((ttype == "page" || ttype == "webview") && !string.IsNullOrEmpty(tid))
                                        {
                                            send("Target.attachToTarget", new Dictionary<string, object> { { "targetId", tid }, { "flatten", true } }, null);
                                        }
                                    }
                                }
                                else if (method == "Target.attachedToTarget")
                                {
                                    var prm = obj.ContainsKey("params") ? obj["params"] as Dictionary<string, object> : null;
                                    string sid = prm != null && prm.ContainsKey("sessionId") ? Convert.ToString(prm["sessionId"]) : "";
                                    var ti = prm != null && prm.ContainsKey("targetInfo") ? prm["targetInfo"] as Dictionary<string, object> : null;
                                    string ttype = ti != null && ti.ContainsKey("type") ? Convert.ToString(ti["type"]) : "";
                                    string turl = ti != null && ti.ContainsKey("url") ? Convert.ToString(ti["url"]) : "";
                                    if (!string.IsNullOrEmpty(sid) && ttype == "page" && turl.StartsWith("app://", StringComparison.OrdinalIgnoreCase))
                                    {
                                        bool isNew = false;
                                        bool becamePrimary = false;
                                        lock (sessionLock)
                                        {
                                            if (!pageSessions.ContainsKey(sid))
                                            {
                                                pageSessions[sid] = new HashSet<string>();
                                                isNew = true;
                                            }
                                            if (string.IsNullOrEmpty(primarySessionId))
                                            {
                                                primarySessionId = sid;
                                                becamePrimary = true;
                                            }
                                        }
                                        if (isNew)
                                        {
                                            Log(logPath, "Attached session=" + sid + " type=" + ttype + " primary=" + becamePrimary + " url=" + turl);
                                            send("Page.enable", new Dictionary<string, object>(), sid);
                                            send("Page.addScriptToEvaluateOnNewDocument", new Dictionary<string, object> { { "source", buildBootBundle() } }, sid);
                                            injectIntoSession(sid, becamePrimary);

                                            if (becamePrimary)
                                            {
                                                if (!string.IsNullOrEmpty(capturePath) && !captureScheduled)
                                                {
                                                    captureScheduled = true;
                                                    string capSid = sid;
                                                    Thread capThread = new Thread(() =>
                                                    {
                                                        try
                                                        {
                                                            Thread.Sleep(Math.Max(6000, captureDelayMs));
                                                            if (stopAll) return;
                                                            // Re-apply once right after React finishes mounting <main> so shell color sampling is exact
                                                            send("Runtime.evaluate", new Dictionary<string, object> { { "expression", "window.__astraApplyConfig && window.__astraApplyConfig();" }, { "silent", true } }, capSid);
                                                            Thread.Sleep(500);
                                                            statusMsgId = send("Runtime.evaluate", new Dictionary<string, object> { { "expression", "window.__astraGetStatus ? window.__astraGetStatus() : null" }, { "returnByValue", true } }, capSid);
                                                            Thread.Sleep(400);
                                                            captureMsgId = send("Page.captureScreenshot", new Dictionary<string, object> { { "format", "png" } }, capSid);
                                                        }
                                                        catch { }
                                                    });
                                                    capThread.IsBackground = true;
                                                    capThread.Start();
                                                }
                                            }
                                        }
                                    }
                                }
                                else if (method == "Page.frameNavigated")
                                {
                                    string sid = obj.ContainsKey("sessionId") ? Convert.ToString(obj["sessionId"]) : "";
                                    var prm = obj.ContainsKey("params") ? obj["params"] as Dictionary<string, object> : null;
                                    var fr = prm != null && prm.ContainsKey("frame") ? prm["frame"] as Dictionary<string, object> : null;
                                    bool isTop = (fr == null || !fr.ContainsKey("parentId") || string.IsNullOrEmpty(Convert.ToString(fr["parentId"])));
                                    if (!string.IsNullOrEmpty(sid) && isTop)
                                    {
                                        lock (sessionLock)
                                        {
                                            HashSet<string> streamed;
                                            if (pageSessions.TryGetValue(sid, out streamed)) streamed.Clear();
                                        }
                                        injectIntoSession(sid, false);
                                    }
                                }
                                else if (method == "Page.loadEventFired")
                                {
                                    string sid = obj.ContainsKey("sessionId") ? Convert.ToString(obj["sessionId"]) : "";
                                    if (!string.IsNullOrEmpty(sid))
                                    {
                                        injectIntoSession(sid, false);
                                    }
                                }
                                else if (method == "Target.detachedFromTarget")
                                {
                                    var prm = obj.ContainsKey("params") ? obj["params"] as Dictionary<string, object> : null;
                                    string sid = prm != null && prm.ContainsKey("sessionId") ? Convert.ToString(prm["sessionId"]) : "";
                                    if (!string.IsNullOrEmpty(sid))
                                    {
                                        lock (sessionLock)
                                        {
                                            pageSessions.Remove(sid);
                                            if (primarySessionId == sid) primarySessionId = "";
                                        }
                                    }
                                }
                            }
                            catch { }
                        }
                        else
                        {
                            buf.WriteByte(chunk[i]);
                        }
                    }
                }
            }
            finally
            {
                stopAll = true;
                writeSignal.Set();
                try { writerThread.Join(800); } catch { }
                try { watcherThread.Join(800); } catch { }
            }
        }

        public static void WatchLoop(
            string codexExe,
            string bootPath,
            string cssPath,
            string configPath,
            string mediaDir,
            string logPath,
            string stopFlagPath)
        {
            int mySession = Process.GetCurrentProcess().SessionId;
            var managedPids = new HashSet<int>();
            var ignoredPids = new HashSet<int>();
            int tick = 0;

            foreach (int pid in FindRootCodexPids(codexExe, mySession))
                ignoredPids.Add(pid);

            Log(logPath, "Native-icon watcher active inside MSIX package (ignored existing=" + ignoredPids.Count + ")");

            while (true)
            {
                try
                {
                    if (File.Exists(stopFlagPath))
                    {
                        Log(logPath, "Stop flag detected; exiting watcher cleanly.");
                        return;
                    }
                    if ((++tick % 20) == 0 && !File.Exists(codexExe))
                    {
                        Log(logPath, "Codex executable path updated; exiting watcher.");
                        return;
                    }

                    var roots = FindRootCodexPids(codexExe, mySession);
                    var alive = new HashSet<int>(roots);
                    ignoredPids.RemoveWhere(p => !alive.Contains(p));
                    managedPids.RemoveWhere(p => !alive.Contains(p));

                    foreach (int pid in roots)
                    {
                        if (ignoredPids.Contains(pid) || managedPids.Contains(pid)) continue;
                        if (HasVisibleWindow(pid))
                        {
                            ignoredPids.Add(pid);
                            continue;
                        }
                        if (TerminatePid(pid))
                        {
                            Thread.Sleep(120);
                            int childPid = LaunchDetachedAndServe(codexExe, bootPath, cssPath, configPath, mediaDir, logPath, managedPids);
                            if (childPid > 0)
                            {
                                lock (managedPids) { managedPids.Add(childPid); }
                            }
                        }
                        else
                        {
                            ignoredPids.Add(pid);
                        }
                    }
                }
                catch (Exception ex)
                {
                    Log(logPath, "WatchLoop tick error: " + ex.Message);
                }
                Thread.Sleep(220);
            }
        }

        private static int LaunchDetachedAndServe(
            string codexExe, string bootPath, string cssPath, string configPath, string mediaDir, string logPath, HashSet<int> managedPids)
        {
            var sa = new SECURITY_ATTRIBUTES { nLength = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES)), bInheritHandle = true };
            IntPtr childRead, parentWrite, parentRead, childWrite;
            if (!CreatePipe(out childRead, out parentWrite, ref sa, 262144)) return -1;
            if (!CreatePipe(out parentRead, out childWrite, ref sa, 262144)) { CloseHandle(childRead); CloseHandle(parentWrite); return -1; }
            SetHandleInformation(parentWrite, HANDLE_FLAG_INHERIT, 0);
            SetHandleInformation(parentRead, HANDLE_FLAG_INHERIT, 0);

            string extraArgs = string.Format("--remote-debugging-pipe --remote-debugging-io-pipes={0},{1}", childRead.ToInt64(), childWrite.ToInt64());
            string cmdLine = "\"" + codexExe + "\" " + extraArgs;
            PROCESS_INFORMATION pi;
            bool ok = StartProcessWithHandles(codexExe, cmdLine, new[] { childRead, childWrite }, out pi);
            CloseHandle(childRead);
            CloseHandle(childWrite);
            if (!ok) { CloseHandle(parentRead); CloseHandle(parentWrite); return -1; }
            CloseHandle(pi.hThread);
            int childPid = (int)pi.dwProcessId;
            IntPtr hProc = pi.hProcess;
            lock (managedPids) { managedPids.Add(childPid); }

            Thread sessionThread = new Thread(() =>
            {
                try
                {
                    using (var rs = new FileStream(new SafeFileHandle(parentRead, true), FileAccess.Read, 16384, false))
                    using (var ws = new FileStream(new SafeFileHandle(parentWrite, true), FileAccess.Write, 16384, false))
                    {
                        ServeCdpSession(rs, ws, hProc, bootPath, cssPath, configPath, mediaDir, logPath, null, 0, false);
                    }
                }
                catch (Exception ex) { Log(logPath, "Detached session error: " + ex.Message); }
                finally
                {
                    CloseHandle(hProc);
                    lock (managedPids) { managedPids.Remove(childPid); }
                }
            });
            sessionThread.IsBackground = true;
            sessionThread.Start();
            return childPid;
        }

        private static List<int> FindRootCodexPids(string codexExe, int sessionId)
        {
            var result = new List<int>();
            string targetNorm = Path.GetFullPath(codexExe);
            string exeName = Path.GetFileNameWithoutExtension(codexExe);
            Process[] procs = Process.GetProcessesByName(exeName);
            if (procs.Length == 0) return result;
            var byPid = new HashSet<int>();
            try
            {
                foreach (var p in procs) { try { byPid.Add(p.Id); } catch { } }
                foreach (var p in procs)
                {
                    try
                    {
                        if (p.SessionId != sessionId) continue;
                        string img = QueryProcessImagePath(p.Id);
                        if (string.IsNullOrEmpty(img) || !string.Equals(Path.GetFullPath(img), targetNorm, StringComparison.OrdinalIgnoreCase)) continue;
                        if (byPid.Contains(GetParentPid(p.Id))) continue;
                        result.Add(p.Id);
                    }
                    catch { }
                }
            }
            finally { foreach (var p in procs) p.Dispose(); }
            return result;
        }

        private static bool TerminatePid(int pid)
        {
            IntPtr h = OpenProcess(PROCESS_TERMINATE, false, (uint)pid);
            if (h == IntPtr.Zero) return false;
            try { return TerminateProcess(h, 0); } finally { CloseHandle(h); }
        }

        private static string QueryProcessImagePath(int pid)
        {
            IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)pid);
            if (h == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(1024);
                int len = sb.Capacity;
                return QueryFullProcessImageNameW(h, 0, sb, ref len) ? sb.ToString(0, len) : null;
            }
            finally { CloseHandle(h); }
        }

        private static int GetParentPid(int pid)
        {
            IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if (snap == INVALID_HANDLE_VALUE) return 0;
            try
            {
                var entry = new PROCESSENTRY32 { dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32)) };
                if (Process32First(snap, ref entry))
                {
                    do { if (entry.th32ProcessID == (uint)pid) return (int)entry.th32ParentProcessID; }
                    while (Process32Next(snap, ref entry));
                }
            }
            finally { CloseHandle(snap); }
            return 0;
        }

        private static bool HasVisibleWindow(int pid)
        {
            bool found = false;
            EnumWindows((hWnd, lParam) =>
            {
                uint wpid;
                GetWindowThreadProcessId(hWnd, out wpid);
                if (wpid == (uint)pid && IsWindowVisible(hWnd)) { found = true; return false; }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private static bool StartProcessWithHandles(string appPath, string cmdLine, IntPtr[] handles, out PROCESS_INFORMATION pi)
        {
            pi = new PROCESS_INFORMATION();
            IntPtr lpSize = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref lpSize);
            IntPtr attrList = Marshal.AllocHGlobal(lpSize);
            GCHandle pin = GCHandle.Alloc(handles, GCHandleType.Pinned);
            try
            {
                if (!InitializeProcThreadAttributeList(attrList, 1, 0, ref lpSize)) return false;
                if (!UpdateProcThreadAttribute(
                    attrList, 0, (IntPtr)PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                    pin.AddrOfPinnedObject(), (IntPtr)(handles.Length * IntPtr.Size),
                    IntPtr.Zero, IntPtr.Zero))
                {
                    DeleteProcThreadAttributeList(attrList);
                    return false;
                }
                var si = new STARTUPINFOEX();
                si.StartupInfo.cb = Marshal.SizeOf(typeof(STARTUPINFOEX));
                si.lpAttributeList = attrList;
                var sb = new StringBuilder(cmdLine);
                bool ok = CreateProcessW(
                    appPath, sb, IntPtr.Zero, IntPtr.Zero, true,
                    EXTENDED_STARTUPINFO_PRESENT, IntPtr.Zero, Path.GetDirectoryName(appPath),
                    ref si, out pi);
                DeleteProcThreadAttributeList(attrList);
                return ok;
            }
            finally
            {
                pin.Free();
                Marshal.FreeHGlobal(attrList);
            }
        }

        private const uint HANDLE_FLAG_INHERIT = 0x00000001;
        private const uint PROCESS_TERMINATE = 0x0001;
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        private const uint TH32CS_SNAPPROCESS = 0x00000002;
        private const uint EXTENDED_STARTUPINFO_PRESENT = 0x00080000;
        private const int PROC_THREAD_ATTRIBUTE_HANDLE_LIST = 0x00020002;
        private static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        [StructLayout(LayoutKind.Sequential)]
        private struct SECURITY_ATTRIBUTES { public int nLength; public IntPtr lpSecurityDescriptor; [MarshalAs(UnmanagedType.Bool)] public bool bInheritHandle; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public uint dwProcessId, dwThreadId; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32
        {
            public uint dwSize, cntUsage, th32ProcessID; public IntPtr th32DefaultHeapID;
            public uint th32ModuleID, cntThreads, th32ParentProcessID; public int pcPriClassBase; public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
        }

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CreatePipe(out IntPtr hRead, out IntPtr hWrite, ref SECURITY_ATTRIBUTES sa, uint nSize);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetHandleInformation(IntPtr hObject, uint dwMask, uint dwFlags);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr hObject);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool InitializeProcThreadAttributeList(IntPtr lpAttributeList, int dwAttributeCount, int dwFlags, ref IntPtr lpSize);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool UpdateProcThreadAttribute(IntPtr lpAttributeList, uint dwFlags, IntPtr Attribute, IntPtr lpValue, IntPtr cbSize, IntPtr lpPreviousValue, IntPtr lpReturnSize);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern void DeleteProcThreadAttributeList(IntPtr lpAttributeList);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool CreateProcessW(string lpApplicationName, StringBuilder lpCommandLine, IntPtr lpProcessAttributes, IntPtr lpThreadAttributes, bool bInheritHandles, uint dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref STARTUPINFOEX lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName, ref int lpdwSize);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool Process32First(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool Process32Next(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    }
}
'@
  Add-Type -TypeDefinition $csharp -ReferencedAssemblies @('System.Web.Extensions') -ErrorAction Stop
}

if ($OuterLaunch) {
  $pkg = Get-CodexPackageInfo
  if (Test-NamedMutexExists -Name 'Local\AstraCodexGlass_ActiveSession_v1') {
    Write-AstraLog 'AstraCodexGlass session already active; skipping duplicate launch.'
    exit 0
  }
  # Sync Codex native appearanceTheme in config.toml so Win32 titleBarOverlay (- [] X) matches Day/Night!
  try {
    $syncScript = Join-Path $RootDir 'sync_codex_theme.ps1'
    if ((Test-Path -LiteralPath $syncScript) -and (Test-Path -LiteralPath $ConfigFile)) {
      $cfgObj = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
      $m = if ($cfgObj.enabled -eq $false) { 'restore' } elseif ($cfgObj.theme -eq 'night') { 'night' } else { 'day' }
      & $syncScript -Mode $m
    }
  } catch { Write-AstraLog "Theme sync warn: $($_.Exception.Message)" }
  $existing = @(Get-Process ChatGPT -ErrorAction SilentlyContinue)
  if ($existing.Count -gt 0) {
    if ($AutoRestart) {
      Stop-PlainCodex -Executable $pkg.Executable
    } else {
      Add-Type -AssemblyName System.Windows.Forms
      $ans = [System.Windows.Forms.MessageBox]::Show(
        "检测到原生 Codex 正在运行。`n`n点击「是」将重启 Codex（完整保留原有账号、项目与聊天记录）并开启《群星龙王》毛玻璃动态壁纸。",
        '《群星龙王》Codex 毛玻璃皮肤',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
      )
      if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { exit 0 }
      Stop-PlainCodex -Executable $pkg.Executable
    }
  }
  $psExe = (Get-Command powershell.exe -ErrorAction Stop).Source
  $innerArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File `"$PSCommandPath`" -InnerLaunch -CodexExe `"$($pkg.Executable)`""
  if ($CapturePath) {
    $innerArgs += " -CapturePath `"$CapturePath`" -CaptureDelayMs $CaptureDelayMs"
    if ($StopAfterCapture) { $innerArgs += ' -StopAfterCapture' }
  }
  Write-AstraLog "OuterLaunch -> Invoke-CommandInDesktopPackage Family=$($pkg.Family) AppId=$($pkg.AppId)"
  Invoke-CommandInDesktopPackage -PackageFamilyName $pkg.Family -AppId $pkg.AppId -Command $psExe -Args $innerArgs -PreventBreakaway
  exit 0
}

if ($OuterWatch) {
  Remove-Item -LiteralPath $StopWatchFlag -Force -ErrorAction SilentlyContinue
  if (Test-NamedMutexExists -Name 'Local\AstraCodexGlass_WatchInPkg_v1') {
    Write-AstraLog 'Native-icon watcher already running.'
    exit 0
  }
  $pkg = Get-CodexPackageInfo
  $psExe = (Get-Command powershell.exe -ErrorAction Stop).Source
  $innerArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File `"$PSCommandPath`" -InnerWatch -CodexExe `"$($pkg.Executable)`""
  Write-AstraLog "OuterWatch -> Invoke-CommandInDesktopPackage Family=$($pkg.Family) AppId=$($pkg.AppId)"
  Invoke-CommandInDesktopPackage -PackageFamilyName $pkg.Family -AppId $pkg.AppId -Command $psExe -Args $innerArgs -PreventBreakaway
  exit 0
}

if ($InnerLaunch) {
  if (-not $CodexExe) { $CodexExe = (Get-CodexPackageInfo).Executable }
  $created = $false
  $mutex = [System.Threading.Mutex]::new($true, 'Local\AstraCodexGlass_ActiveSession_v1', [ref]$created)
  if (-not $created) {
    $mutex.Dispose()
    exit 0
  }
  try {
    Initialize-AstraPipeEngine
    [void][AstraCodex.PipeEngine]::LaunchAndServe(
      $CodexExe, $BootFile, $CssFile, $ConfigFile, $MediaDir, $LogFile,
      $CapturePath, $CaptureDelayMs, [bool]$StopAfterCapture
    )
  } finally {
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
  }
  exit 0
}

if ($InnerWatch) {
  if (-not $CodexExe) { $CodexExe = (Get-CodexPackageInfo).Executable }
  $created = $false
  $mutex = [System.Threading.Mutex]::new($true, 'Local\AstraCodexGlass_WatchInPkg_v1', [ref]$created)
  if (-not $created) {
    $mutex.Dispose()
    exit 0
  }
  try {
    Initialize-AstraPipeEngine
    [AstraCodex.PipeEngine]::WatchLoop(
      $CodexExe, $BootFile, $CssFile, $ConfigFile, $MediaDir, $LogFile, $StopWatchFlag
    )
  } finally {
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
  }
  exit 0
}
