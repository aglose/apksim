# One offline, disposable Windows VM. Stage only the runtime, its two prerequisites
# and the specified APK. Never expose the APK's parent folder or the host's state.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$prepare = $args.Count -eq 2 -and $args[0] -eq '--prepare'
if (-not $prepare -and $args.Count -ne 1) { throw 'Usage: apksim.ps1 sandbox [--prepare] app.apk' }
$apk = Get-Item -LiteralPath $args[-1]
if ($apk.PSIsContainer -or $apk.Extension -ne '.apk') { throw 'Supply one APK file.' }
if (-not $prepare) {
  $sandbox = Join-Path $env:SystemRoot 'System32\WindowsSandbox.exe'
  if (-not (Test-Path -LiteralPath $sandbox)) { throw 'Enable Windows Sandbox in Windows Features and restart Windows first.' }
}
$git = Split-Path (Split-Path (Get-Command git.exe -CommandType Application | Select-Object -First 1).Source)
if (-not (Test-Path -LiteralPath (Join-Path $git 'bin\bash.exe'))) { throw 'Install Git for Windows.' }
if (-not $env:JAVA_HOME -or -not (Test-Path -LiteralPath (Join-Path $env:JAVA_HOME 'bin\java.exe')) -or
    -not (Select-String -LiteralPath (Join-Path $env:JAVA_HOME 'release') -Pattern '^JAVA_VERSION="24([.]|")')) {
  throw 'Set JAVA_HOME to a dedicated Windows x64 JDK 24 installation.'
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('apksim-' + [Guid]::NewGuid().ToString('N'))
$stage = Join-Path $temp 'readonly'
$wsb = Join-Path $temp 'apksim.wsb'
$keep = $false
function Copy-StageFile([string]$source, [string]$name) {
  $dest = Join-Path $stage $name
  [IO.Directory]::CreateDirectory((Split-Path $dest)) | Out-Null
  [IO.File]::Copy($source, $dest)
}
function Copy-StageTree([string]$source, [string]$name) {
  $dir = Get-Item -LiteralPath $source
  if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing linked directory $source" }
  foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing linked file $item" }
    $target = Join-Path $name $item.Name
    if ($item.PSIsContainer) { Copy-StageTree $item.FullName $target }
    else { Copy-StageFile $item.FullName $target }
  }
}
New-Item -ItemType Directory -Path $temp | Out-Null
try {
  foreach ($f in @('apksim','apksim.ps1','scripts/launch-config.sh','scripts/launch-options.tsv',
      'scripts/device-profile-args.py','work/apksim.jar','work/runtime/android-all-flat.jar',
      'work/runtime/libandroid_runtime.dll','work/runtime/robolectric-nativeruntime.dll')) {
    Copy-StageFile (Join-Path $root $f) $f
  }
  foreach ($dir in @('fonts','hyphen-data','icu')) {
    Copy-StageTree (Join-Path $root "work/runtime/$dir") "work/runtime/$dir"
  }
  foreach ($dir in @('work/runtime/lib','work/experimental')) {
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root $dir) -Filter '*.jar' -File) {
      Copy-StageFile $file.FullName (Join-Path $dir $file.Name)
    }
  }
  foreach ($dll in @('libelfloader','libwinpthread-1','avcodec-61','avutil-59','swscale-8',
      'libaudioenc','libsimaudio','libvtdecoder','gles/libEGL','gles/libGLESv2')) {
    $file = "work/runtime/$dll.dll"
    if (Test-Path -LiteralPath (Join-Path $root $file)) { Copy-StageFile (Join-Path $root $file) $file }
  }
  Copy-StageTree $env:JAVA_HOME 'jdk'
  Copy-StageTree $git 'git'
  Copy-StageFile $apk.FullName 'app.apk'
  @'
$ErrorActionPreference = 'Stop'
$env:JAVA_HOME = 'C:\apksim\jdk'
$env:Path = "C:\apksim\git\cmd;$env:JAVA_HOME\bin;$env:Path"
$env:APKSIM_HOME = Join-Path $env:LOCALAPPDATA 'apksim'
New-Item -ItemType Directory -Path $env:APKSIM_HOME -Force | Out-Null
Set-Location $env:APKSIM_HOME
& C:\apksim\apksim.ps1 native --no-defaults --no-autofill C:\apksim\app.apk
'@ | Set-Content -LiteralPath (Join-Path $stage 'start.ps1') -Encoding UTF8
  $folder = [Security.SecurityElement]::Escape($stage)
  @"
<Configuration>
  <Networking>Disable</Networking>
  <VGpu>Disable</VGpu>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <PrinterRedirection>Disable</PrinterRedirection>
  <AudioInput>Disable</AudioInput>
  <VideoInput>Disable</VideoInput>
  <MappedFolders><MappedFolder>
    <HostFolder>$folder</HostFolder>
    <SandboxFolder>C:\apksim</SandboxFolder>
    <ReadOnly>true</ReadOnly>
  </MappedFolder></MappedFolders>
  <LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\apksim\start.ps1</Command></LogonCommand>
</Configuration>
"@ | Set-Content -LiteralPath $wsb -Encoding UTF8
  if ($prepare) {
    $keep = $true
    Write-Output $wsb
  } else {
    $vm = Start-Process -FilePath $sandbox -ArgumentList ('"' + $wsb + '"') -Wait -PassThru
    if ($vm.ExitCode) { throw "Windows Sandbox exited with code $($vm.ExitCode)." }
  }
} finally {
  if (-not $keep) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
exit 0
