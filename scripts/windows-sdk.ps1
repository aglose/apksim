# Android SDK route. Require a named emulator or an explicit emulator serial.
$ErrorActionPreference = 'Stop'
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$emulator = Join-Path $sdk 'emulator\emulator.exe'
if (-not (Test-Path -LiteralPath $adb)) { throw 'Install Android SDK Platform-Tools and set ANDROID_HOME.' }
$gpu = 'auto'
$serial = $avd = $test = $null
$install = @()
$packages = @()
for ($i=0; $i -lt $args.Count; $i++) {
  if ($args[$i] -in @("--avd","--serial","--gpu","--instrument") -and $i+1 -ge $args.Count) { throw "Missing operand for $($args[$i])" }
  switch -CaseSensitive ($args[$i]) {
    '--avd' { $avd = $args[++$i] }
    '--serial' { $serial = $args[++$i] }
    '--gpu' { $gpu = $args[++$i] }
    '--replace' { $install = @('-r') }
    '--instrument' { $test = $args[++$i] }
    default {
      if ($args[$i] -like '-*') { throw "Unsupported SDK option $($args[$i])" }
      $packages += (Get-Item -LiteralPath $args[$i]).FullName
    }
  }
}
if (-not $packages.Count -or ([bool]$serial -eq [bool]$avd)) {
  throw 'Usage: apksim.ps1 sdk (--avd NAME | --serial emulator-N) [--gpu auto|host|software] [--replace] [--instrument TEST.apk] BASE.apk [SPLIT.apk ...]'
}
if ($serial -and $serial -cnotmatch '^emulator-[0-9]{4,5}$') { throw 'Only an Android emulator can be targeted.' }
if ($gpu -notin @('auto','host','software')) { throw 'Expected --gpu auto, host or software.' }
$aapt = Get-ChildItem -Path (Join-Path $sdk 'build-tools\*\aapt.exe') | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $aapt) { throw 'Install Android SDK Build-Tools.' }
function Read-ApkName([string]$file) {
  $badging = @(& $aapt.FullName dump badging $file)
  if ($LASTEXITCODE -or $badging[0] -cnotmatch "^package: name='([A-Za-z0-9_.]+)'") { throw "Cannot read APK package from $file" }
  return $Matches[1]
}
$package = Read-ApkName $packages[0]
if ($test) { $test = (Get-Item -LiteralPath $test).FullName; $testPackage = Read-ApkName $test }
if ($avd) {
  if ($avd -cnotmatch '^[A-Za-z0-9_.-]+$' -or $avd.StartsWith('-')) { throw 'Invalid AVD name.' }
  $names = @(& $emulator -list-avds)
  if ($LASTEXITCODE -or $names -cnotcontains $avd) { throw "AVD '$avd' not found. Available: $names" }
  $used = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port
  $port = 5554
  while ($port -le 5682 -and ($port -in $used -or ($port+1) -in $used)) { $port += 2 }
  if ($port -gt 5682) { throw 'No emulator port is free.' }
  $serial = "emulator-$port"
  $process = Start-Process -FilePath $emulator -ArgumentList @('-avd',$avd,'-read-only','-no-snapshot','-gpu',$gpu,'-port',$port) -PassThru
  Write-Host "Starting $avd ($serial) with temporary storage"
}
function Invoke-AndroidTool {
  & $adb -s $serial @args
  if ($LASTEXITCODE) { throw "adb failed on $serial (exit $LASTEXITCODE)." }
}
$deadline = [DateTime]::UtcNow.AddMinutes(4)
do {
  try { $ready = & $adb -s $serial shell getprop sys.boot_completed 2>$null } catch { $ready = $null }
  if ($LASTEXITCODE -eq 0 -and "$ready".Trim() -eq '1') { break }
  if ($avd -and $process.HasExited -and $process.ExitCode) { throw "The emulator exited ($($process.ExitCode))." }
  if ([DateTime]::UtcNow -ge $deadline) { throw "Timed out waiting for $serial." }
  Start-Sleep -Seconds 1
} while ($true)
$actual = @(Invoke-AndroidTool emu avd name)[0]
if (-not $actual -or ($avd -and $avd -cne $actual)) { throw 'The emulator did not report the expected AVD name.' }
$verb = if ($packages.Count -gt 1) { 'install-multiple' } else { 'install' }
Invoke-AndroidTool $verb @install @packages
if ($test) {
  Invoke-AndroidTool install @install $test
  $targets = @(Invoke-AndroidTool shell pm list instrumentation $package)
  foreach ($line in $targets) {
    if ($line -cmatch '^instrumentation:([A-Za-z0-9_.]+/[-A-Za-z0-9_.$]+) ' -and $Matches[1].StartsWith("$testPackage/")) {
      $result = Invoke-AndroidTool shell am instrument -w $Matches[1]
      $result
      if (-not ($result -match '^OK \(')) { throw 'Instrumentation did not report success.' }
      exit 0
    }
  }
  throw "No instrumentation in $testPackage for $package."
}
$result = Invoke-AndroidTool shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p $package
$result
if (-not ($result -match '^Status: ok')) { throw "Could not start $package on $serial." }
