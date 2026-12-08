# FDE Workbench - one-line install/upgrade (Windows PowerShell)
# Usage (PowerShell):
#   iwr https://raw.githubusercontent.com/153922740-svg/zq-fde-release/main/install/install.ps1 -UseBasicParsing | iex
# Options: $env:FDE_HOME = "C:\path"   $env:FDE_VERSION = "1.4.1"   $env:FDE_WORKBENCH_PORT = "18200"
$ErrorActionPreference = "Stop"

$BASE   = if ($env:FDE_BASE)   { $env:FDE_BASE }   else { "https://raw.githubusercontent.com/153922740-svg/zq-fde-release/main" }
$DL     = if ($env:FDE_DL_BASE){ $env:FDE_DL_BASE }else { "https://github.com/153922740-svg/zq-fde-release/releases/download" }
$DEST   = if ($env:FDE_HOME)   { $env:FDE_HOME }   else { Join-Path $env:LOCALAPPDATA "fde-workbench" }
$PORT   = if ($env:FDE_WORKBENCH_PORT) { $env:FDE_WORKBENCH_PORT } else { "18200" }
$TASK   = "FDE-Workbench-$PORT"
$TMP    = Join-Path $env:TEMP ("fde-inst-" + [guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Force -Path $TMP | Out-Null

function Say($m) { Write-Output $m }
function Die($m) { Write-Output ("[X] " + $m); exit 1 }

Say "== 1/6 fetch versions.json =="
$vj = Join-Path $TMP "versions.json"
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
try { Invoke-WebRequest -Uri "$BASE/install/versions.json?t=$ts" -OutFile $vj -UseBasicParsing -TimeoutSec 60 } catch { Die ("versions.json fetch failed: " + $_.Exception.Message) }
$ver = $env:FDE_VERSION
if (-not $ver) {
  $m = [regex]::Match((Get-Content $vj -Raw), '"latest"\s*:\s*"([^"]+)"')
  if (-not $m.Success) { Die "no latest field in versions.json" }
  $ver = $m.Groups[1].Value
}
$zipName = "fde-workbench-v$ver.zip"
$m2 = [regex]::Match((Get-Content $vj -Raw), '"' + [regex]::Escape($zipName) + '"\s*:\s*"([0-9a-fA-F]{64})"')
if (-not $m2.Success) { Die ("no sha256 for " + $zipName) }
$shaWant = $m2.Groups[1].Value.ToLower()
Say ("   version $ver  sha256 " + $shaWant.Substring(0,12) + "...")

Say "== 2/6 download =="
$zip = Join-Path $TMP $zipName
try { Invoke-WebRequest -Uri "$DL/v$ver/$zipName" -OutFile $zip -UseBasicParsing -TimeoutSec 900 } catch { Die ("download failed: " + $_.Exception.Message) }
Say ("   " + (Get-Item $zip).Length + " bytes")

Say "== 3/6 verify sha256 =="
$shaGot = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($shaGot -ne $shaWant) { Die ("sha256 mismatch: want $shaWant got $shaGot (aborted)") }
Say "   OK"

Say "== 4/6 backup =="
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$bak = ""
if (Test-Path $DEST) {
  $bak = "$DEST.bak-$stamp"
  $keep = Join-Path $TMP "keep"
  New-Item -ItemType Directory -Force -Path $keep | Out-Null
  if (Test-Path (Join-Path $DEST "work")) { Copy-Item (Join-Path $DEST "work") (Join-Path $keep "work") -Recurse -Force }
  if (Test-Path (Join-Path $DEST "data")) { Copy-Item (Join-Path $DEST "data") (Join-Path $keep "data") -Recurse -Force }
  schtasks /End /TN $TASK 2>$null | Out-Null
  Start-Sleep -Seconds 2
  Move-Item $DEST $bak
  Say ("   backup: " + $bak)
} else { Say "   fresh install" }

Say "== 5/6 extract =="
$xd = Join-Path $TMP "x"
Expand-Archive -Path $zip -DestinationPath $xd -Force
$src = (Get-ChildItem $xd -Directory | Select-Object -First 1).FullName
if (-not $src) { Die "no top-level folder in zip" }
New-Item -ItemType Directory -Force -Path (Split-Path $DEST) | Out-Null
Move-Item $src $DEST
$keep = Join-Path $TMP "keep"
if (Test-Path (Join-Path $keep "work")) { New-Item -ItemType Directory -Force -Path (Join-Path $DEST "work") | Out-Null; Copy-Item (Join-Path $keep "work\*") (Join-Path $DEST "work") -Recurse -Force }
if (Test-Path (Join-Path $keep "data")) { New-Item -ItemType Directory -Force -Path (Join-Path $DEST "data") | Out-Null; Copy-Item (Join-Path $keep "data\*") (Join-Path $DEST "data") -Recurse -Force }
Say ("   installed to " + $DEST)

Say "== 6/6 register service and self-check =="
$node = (Get-Command node -ErrorAction SilentlyContinue)
if (-not $node) {
  $cand = @("D:\nodejs\node-v22.20.0-win-x64\node.exe", "C:\Program Files\nodejs\node.exe")
  foreach ($c in $cand) { if (Test-Path $c) { $node = @{ Source = $c }; break } }
}
if (-not $node) { Die "node not found; install Node.js 22+ first" }
$nodeExe = $node.Source
$cmdFile = Join-Path $DEST "start-fde-wb.cmd"
$lines = @("@echo off", "cd /d `"$DEST`"", "set FDE_WORKBENCH_PORT=$PORT", "`"$nodeExe`" `"$DEST\scripts\workbench_serve.js`"")
Set-Content -Path $cmdFile -Value $lines -Encoding ASCII
schtasks /Create /SC ONSTART /TN $TASK /TR "`"$cmdFile`"" /RL HIGHEST /F | Out-Null
schtasks /Run /TN $TASK | Out-Null

$ok = $false
for ($i = 0; $i -lt 8; $i++) {
  Start-Sleep -Seconds 3
  try {
    $r = (Invoke-WebRequest -Uri "http://127.0.0.1:$PORT/version" -UseBasicParsing -TimeoutSec 5).Content
    if ($r -match [regex]::Escape("`"version`":`"$ver`"")) { Say ("   self-check OK: " + $r); $ok = $true; break }
  } catch { }
}
if (-not $ok) { Die ("service not responding on $PORT with version $ver. rollback: rmdir /s `"$DEST`" & move `"$bak`" `"$DEST`"") }

Say ""
Say "Done. FDE Workbench $ver running at http://127.0.0.1:$PORT"
Say "Home: http://127.0.0.1:$PORT/    Line dev: http://127.0.0.1:$PORT/line-dev"
if ($bak) { Say ("Old version backup: " + $bak) }
Remove-Item $TMP -Recurse -Force -ErrorAction SilentlyContinue
