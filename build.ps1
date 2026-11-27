$ErrorActionPreference = "Stop"
$PluginDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host "==> Validating JS syntax..."
if (Get-Command node -ErrorAction SilentlyContinue) {
  node --check (Join-Path $PluginDir "hooks\hook.mjs")
  node --check (Join-Path $PluginDir "sidecars\speed_panel\main.mjs")
  node --check (Join-Path $PluginDir "sidecars\speed_panel\app.js")
}

$WinDir = if ($env:SYSTEMROOT) { $env:SYSTEMROOT } else { "C:\Windows" }
$FxDir = Join-Path $WinDir "Microsoft.NET\Framework64\v4.0.30319"
if (-not (Test-Path (Join-Path $FxDir "csc.exe"))) {
  $FxDir = Join-Path $WinDir "Microsoft.NET\Framework\v4.0.30319"
}
$Csc = Join-Path $FxDir "csc.exe"
$WpfDir = Join-Path $FxDir "WPF"

$OutDir = Join-Path $PluginDir "bin"
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }
$OutExe = Join-Path $OutDir "token-speed-hud.exe"
$SrcCs = Join-Path $PluginDir "hud\hud.cs"

Write-Host "==> Building Windows HiDPI HUD (token-speed-hud.exe)..."
& $Csc /nologo /optimize+ /target:winexe "/out:$OutExe" "/lib:$WpfDir" `
  /r:System.Windows.Forms.dll `
  /r:System.Drawing.dll `
  /r:System.Web.Extensions.dll `
  /r:UIAutomationClient.dll `
  /r:UIAutomationTypes.dll `
  /r:WindowsBase.dll `
  $SrcCs

Write-Host "==> Built successfully: $OutExe"
