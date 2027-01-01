<#
.SYNOPSIS
  apksim on Windows runs the Linux image in Docker Desktop by default.

.DESCRIPTION
  .\apksim.ps1 --engine art [options] app.apk      experimental local DEX interpreter (JDK 17+, apksim\scripts\build-art.ps1)

  Docker Desktop (WSL2 backend):
  .\apksim.ps1 [apksim options] app.apk            run an APK headless (e.g. --exit-after-first-frame --shot out\app.png)
  .\apksim.ps1 serve [-Apps DIR|FILE] [-Port N]    interactive session in your browser (apksim serve)
  .\apksim.ps1 instrument app.apk test.apk [opts]  run an androidTest suite (scripts/instrument.py), JUnit XML via --xml
  .\apksim.ps1 control APK [-Port N]               run an APK with the control channel published on 127.0.0.1
  .\apksim.ps1 pull                                pull the image
  .\apksim.ps1 shell                               shell in the image

  For Docker only -Port and -Apps are read here. Every other argument, including -e, -v and --, goes to apksim unchanged (this
  script has no param block, so PowerShell's own common parameters do not match them). From a PowerShell prompt, quote
  what PowerShell would read itself: a.B,c.D is a list and a bare -- is dropped, so write
    .\apksim.ps1 instrument app.apk test.apk -e class 'a.B,c.D' '--' --device tablet
  (powershell -File, and a call from cmd, need no quoting). Both operands of -e stay as typed, also when one names a
  file or folder here, and so does the operand of an option that takes a word, number or pattern (--device,
  --bundles-redact, --isolate-classes...: $LiteralOptions below), also after a '--'.
  One port: -Port N, `serve --port N` and `control --control N` are the same thing (two different ports are refused).
  --bind and --token for serve, and --control-bind for control, are set here and refused.

  Environment: APKSIM_IMAGE (default ghcr.io/aglose/apksim:latest; pin a release for CI),
               APKSIM_CACHE_VOLUME (default apksim-cache: translated classes and app data survive between runs),
               APKSIM_DOCKER (default docker; another client, or a stand-in in scripts/windows-check.ps1).
  Paths: the current folder is mounted at /work and the app can write there, so run in a folder that holds only files you
  mean to share. `serve` mounts it read-only. This script, when it is inside the current folder, is mounted read-only
  over itself. An existing file or folder elsewhere has its folder mounted read-only. The values of --shot and --xml
  must be under the current folder (their parent folder is created).
  For an interactive view of the Docker image use `serve`.
#>

$ErrorActionPreference = 'Stop'
$Docker = if ($env:APKSIM_DOCKER) { $env:APKSIM_DOCKER } else { 'docker' }
$Image = if ($env:APKSIM_IMAGE) { $env:APKSIM_IMAGE } else { 'ghcr.io/aglose/apksim:latest' }
$CacheVolume = if ($env:APKSIM_CACHE_VOLUME) { $env:APKSIM_CACHE_VOLUME } else { 'apksim-cache' }
$CacheMount = '/opt/apksim/work/cache'
# Options whose value is a file the app writes: translated whether or not it exists yet, and under the current folder.
$OutputOptions = @('--shot', '--xml')
# Options whose one operand is a word, a number or a pattern, never a path. It is passed as typed: a folder here named like
# the operand (tablet) is not a mount, and a backslash in a regex (id=\d+) is not a path separator. -e takes two operands
# and is handled on its own. What is not listed here is read as a path when it names a file or folder here or has a
# backslash: the launcher's value options are `grep -E "^\s+--[a-z-]+\).*shift 2" apksim`, instrument.py's `add_argument`.
$LiteralOptions = @(
  '--bundles-redact', '--bundles-on', '--bundles-max', '--isolate-classes', '--device', '--appearance', '--locale',
  '--timezone', '--network-profile', '--bluetooth', '--biometrics', '--sensor', '--activity', '--permissions', '--feature', '--skip-library', '--window', '--network-redact',
  '--network-match', '--network-ignore-query', '--network-ignore-header', '--network-host', '--ignore', '--diff',
  '--shard-label', '--source-prefix', '--order', '--record', '--record-format'
)

# The local engine takes Windows paths as typed. Decide before probing Docker or changing any arguments.
# An option's value must not select the local engine or change its native heap.
$localArt = $native = $noNative = $false
for ($i = 0; $i + 1 -lt $args.Count; $i++) {
  $a = [string]$args[$i]
  if ($a -cin '-e','--es','--ez','--network') { $i += 2; continue }
  if ($a -ceq '--engine') {
    if ($args[++$i] -ceq 'art') { $localArt = $true }
    continue
  }
  if ($a -cin '--allow-native','--translate-arm64') { $native = $true; continue }
  if ($a -ceq '--no-native') { $noNative = $true; continue }
  if ($LiteralOptions -ccontains $a -or $OutputOptions -ccontains $a -or $a -cin @(
    '--instrument','--plugin','--ble','--webview','--location','--font-scale','--data-slots','--data-file','--sdcard-file',
    '--adb','--control','--control-token-file','--timeout','--device-profile','--jvm','--network-trust','--network-inspect-rules',
    '--network-unmatched','--network-replay-mark','--network-replay-timing','--wifi','--cellular','--wifi-signal','--header',
    '--header-file','--watchface-apk','--bundles','--record-dir','--record-size','--record-fps','--coverage','--test-outputs',
    '--setting','--health','--network-replay','--network-record','--camera','--camera-sizes','--mic','--audio','--build',
    '--prop','--sysfs','--fold','--status-bar','--nav-bar','--skin','--device-kind','--window-x','--serial','--clock',
    '--anim-scale','--broadcast','--peer','--processes','--process','--anr-timeout','--debug','--precise-waits','--max-fps',
    '--gles','--renderer','--trace','--rec','--rec-window','--rec-checkpoint','--rec-crash-dir','--rec-crash-id','--ui-inspect'
  )) { $i++ }
}
if ($localArt) {
  if ($args[0] -in 'serve','control','instrument','pull','shell') {
    [Console]::Error.WriteLine('--engine art requires a plain launch. Use --control PORT for the control channel.')
    exit 2
  }
  # Avoid loading the PowerShell Management module just to check local files on each launch.
  # A source archive has an apksim subdirectory. Standalone kits keep work beside this file.
  $AndroidRoot = $PSScriptRoot
  if ([IO.File]::Exists([IO.Path]::Combine($PSScriptRoot, 'apksim', 'art', 'jvm.options'))) {
    $AndroidRoot = [IO.Path]::Combine($PSScriptRoot, 'apksim')
  }
  $jar = [IO.Path]::Combine($AndroidRoot, 'work', 'art.jar')
  $options = [IO.Path]::Combine($AndroidRoot, 'art', 'jvm.options')
  if (-not [IO.File]::Exists($jar) -or -not [IO.File]::Exists($options)) {
    [Console]::Error.WriteLine('Missing local engine. Run .\apksim\scripts\build-art.ps1 from the source checkout first.')
    exit 2
  }
  $java = if ($env:OS -eq 'Windows_NT') { 'java.exe' } else { 'java' }
  $jdk = if ($env:APKSIM_JDK) { $env:APKSIM_JDK } else { $env:JAVA_HOME }
  if ($jdk) { $java = [IO.Path]::Combine($jdk, 'bin', $java) }
  if (-not (Get-Command $java -CommandType Application -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine('--engine art needs a JDK 17 or newer. Set JAVA_HOME or put java on PATH.')
    exit 2
  }
  # powershell.exe -File treats brackets in its starting directory as wildcards. It can land in a
  # sibling or in PSHOME. A prompt or a calling script may have deliberately changed location.
  if ($PSVersionTable.PSEdition -eq 'Desktop' -and -not $MyInvocation.Line -and [Environment]::CurrentDirectory.Contains('[')) {
    Set-Location -LiteralPath ([Environment]::CurrentDirectory)
  }
  $ErrorActionPreference = 'Continue'   # Windows PowerShell may report stderr output as an error
  $state = if ($env:APKSIM_HOME) { $env:APKSIM_HOME } elseif ($env:LOCALAPPDATA) {
    [IO.Path]::Combine($env:LOCALAPPDATA, 'apksim')
  } else { [IO.Path]::Combine($AndroidRoot, 'work') }
  $vm = @("@$options", "-Dapksim.state=$state")
  # The build's class archive (ClassArchive.java). A JVM it was not made by ignores it.
  $archive = [IO.Path]::Combine($AndroidRoot, 'work', 'art.options')
  if ([IO.File]::Exists($archive)) { $vm += "@$archive" }
  # An APK's ARM64 libraries need no option (Main.chooseNative), and a larger heap. The JVM's optimizing compiler pays
  # where native code draws every frame (Flutter), or compiles a bundle of plain JavaScript (React Native without Hermes
  # bytecode, which starts with c6 1f bc 03).
  $heavy = $false
  $apk = $null
  if ($args[-1] -and -not $noNative) {
    # Resolve relative to PowerShell's current folder, which can differ from the process's.
    try { $apk = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$args[-1]) }
    catch [System.Management.Automation.SessionStateException] { }  # e.g. a missing drive. Let Java report the bad path.
  }
  if ([IO.File]::Exists($apk)) {
    # On Windows PowerShell, Add-Type would load the Utility module for this one framework assembly.
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
      [void][Reflection.Assembly]::Load('System.IO.Compression.FileSystem, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089')
    } else {
      Add-Type -AssemblyName System.IO.Compression
      Add-Type -AssemblyName System.IO.Compression.FileSystem
    }
    $zip = $null
    try {
      $zip = [IO.Compression.ZipFile]::OpenRead($apk)
      foreach ($entry in $zip.Entries) {
        if ($entry.FullName -clike 'lib/arm64-v8a/*.so') { $native = $true; break }
      }
      $heavy = [bool]$zip.GetEntry('lib/arm64-v8a/libflutter.so')
      $bundle = $zip.GetEntry('assets/index.android.bundle')
      if ($native -and -not $heavy -and $bundle -and $bundle.Length -gt 0) {
        $in = $bundle.Open()
        try { $heavy = $in.ReadByte() -ne 0xc6 -or $in.ReadByte() -ne 0x1f -or $in.ReadByte() -ne 0xbc -or $in.ReadByte() -ne 0x03 }
        finally { $in.Dispose() }
      }
    } catch [IO.InvalidDataException] {
      # Not an APK. The engine says so.
    } finally {
      if ($zip) { $zip.Dispose() }
    }
  }
  # Windows PowerShell's native binder drops empty strings and treats literal quotes as syntax.
  # Quote these arguments ourselves. java.exe reads doubled quotes as one, and backslashes
  # immediately before a quote (including the closing one) must also be doubled.
  if ($PSVersionTable.PSEdition -eq 'Desktop') {
    foreach ($list in $vm, $args) {
      for ($i = 0; $i -lt $list.Count; $i++) {
        $s = [string]$list[$i]
        if ($s -match '^$|^--%$|"|\s.*\\$') {
          $list[$i] = '"' + (($s -replace '(\\*)"', '$1$1""') -replace '(\\+)$', '$1$1') + '"'
        }
      }
    }
  }
  if ($native -and -not $noNative) {
    $vm += '@' + (Join-Path $AndroidRoot 'art/jvm-native.options')
    if ($heavy) { $vm += '@' + (Join-Path $AndroidRoot 'art/jvm-c2.options') }
    # A loaded DLL stays locked until java.exe exits, past the JVM's deleteOnExit hook.
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('apksim-art-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -ErrorAction Stop | Out-Null
    try {
      & $java @vm "-Djava.io.tmpdir=$tmp" -jar $jar @args
      exit $LASTEXITCODE
    } finally {
      Remove-Item -LiteralPath $tmp -Recurse -Force
    }
  } else {
    & $java @vm -jar $jar @args
    exit $LASTEXITCODE
  }
}

# -Port and -Apps are the only arguments read here; everything else is kept as it came.
$Port = 0
$Apps = $null
$Rest = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $args.Count; $i++) {
  $a = [string]$args[$i]
  if ($a -ieq '-Port' -and $i + 1 -lt $args.Count) {
    $n = [int]$args[++$i]
    if ($n -lt 1 -or $n -gt 65535) { throw "-Port needs a port number (1-65535), not '$n'." }
    if ($Port -ne 0 -and $Port -ne $n) { throw "-Port $Port and -Port $n name different ports." }
    $Port = $n
  }
  elseif ($a -ieq '-Apps' -and $i + 1 -lt $args.Count) {
    if ($Apps) { throw '-Apps is given once: add more catalogs with --apps (serve --apps takes a folder or file and repeats).' }
    $Apps = [string]$args[++$i]
  }
  else { $Rest.Add($a) }
}
$Cmd = if ($Rest.Count -gt 0) { $Rest[0] } else { '' }

if ($Cmd -eq '') {
  Get-Help $PSCommandPath -Full | Out-String | Write-Host
  exit 0
}

if (-not (Get-Command $Docker -ErrorAction SilentlyContinue)) {
  throw 'docker not found. Install Docker Desktop (WSL2 backend) and start it.'
}
# docker writes warnings to stderr, which 'Stop' would turn into an error: check the exit code only.
$ErrorActionPreference = 'Continue'
& $Docker info *> $null
if ($LASTEXITCODE -ne 0) { throw 'The Docker engine is not running. Start Docker Desktop.' }
$ErrorActionPreference = 'Stop'

# Use the host's separators when comparing native paths. PowerShell 7 also runs the wrapper checks on Unix.
$Separator = [IO.Path]::DirectorySeparatorChar
$PathComparison = if ($Separator -eq '\') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
$Cwd = [IO.Path]::GetFullPath((Get-Location).ProviderPath)
$CwdPrefix = $Cwd.TrimEnd($Separator) + $Separator
# This script: inside the current folder it would be reachable from the container, so it is mounted read-only over itself.
$ScriptFull = [IO.Path]::GetFullPath($PSCommandPath)
# Mounts for existing paths outside the current folder: folder on the host -> /mnt/N, read-only.
$script:Mounts = [ordered]@{}

function Test-Under([string]$full) {
  return $full.Equals($Cwd, $PathComparison) -or $full.StartsWith($CwdPrefix, $PathComparison)
}

function Get-ContainerRelative([string]$full) {
  if ($full.Equals($Cwd, $PathComparison)) { return '/work' }
  return '/work/' + $full.Substring($CwdPrefix.Length).Replace('\', '/')
}

function Get-FullPath([string]$p) {
  $full = [IO.Path]::GetFullPath([IO.Path]::Combine($Cwd, $p.Replace([char]'\', $Separator)))
  if ($full -eq [IO.Path]::GetPathRoot($full)) { return $full }
  return $full.TrimEnd($Separator)
}

function Test-ExistingPath([string]$p) {
  try { return (Test-Path -LiteralPath $p) } catch { return $false }
}

function Convert-Output([string]$value) {
  $full = Get-FullPath $value
  if (-not (Test-Under $full)) {
    throw "Output '$value' is outside the current folder ($Cwd). Run from the folder it should be written to."
  }
  $parent = Split-Path -Parent $full
  if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  return Get-ContainerRelative $full
}

function Convert-Input([string]$value) {
  if (Test-ExistingPath $value) {
    $full = Get-FullPath (Resolve-Path -LiteralPath $value).ProviderPath
    if (Test-Under $full) { return Get-ContainerRelative $full }
    $item = Get-Item -LiteralPath $full
    $dir = if ($item.PSIsContainer) { $full } else { Split-Path -Parent $full }
    if (-not $script:Mounts.Contains($dir)) { $script:Mounts[$dir] = '/mnt/' + ($script:Mounts.Count + 1) }
    $mount = $script:Mounts[$dir]
    if ($item.PSIsContainer) { return $mount }
    return "$mount/$($item.Name)"
  }
  # Not there (yet): a Windows-style path under the current folder still needs its separators.
  if ($value -match '^[A-Za-z]:[\\/]' -or $value.Contains('\')) {
    $full = Get-FullPath $value
    if (Test-Under $full) { return Get-ContainerRelative $full }
  }
  return $value
}

# What the wrapper sets for a subcommand. A port in apksim's own form is -Port (one port, published and passed on). A bind
# address or a token would undo what the wrapper protects (loopback only, a token), so those are refused.
$ManagedPort = @{ serve = '--port'; control = '--control' }
$ManagedRefused = @{
  serve = @{
    '--bind' = 'serve listens on 0.0.0.0 inside the container and is published on 127.0.0.1 only'
    '--token' = 'serve takes the token in %LOCALAPPDATA%\apksim\serve-token'
  }
  control = @{ '--control-bind' = 'the control port is published on 127.0.0.1 only' }
}

function Resolve-ManagedOptions([string]$cmd, [string[]]$list) {
  $portOption = $ManagedPort[$cmd]
  $refused = $ManagedRefused[$cmd]
  $keep = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $list.Count; $i++) {
    $a = $list[$i]
    if ($a -cin '-e','--es','--ez') {   # both operands are literal: a key or value is not an option of ours
      $keep.Add($a)
      for ($k = 0; $k -lt 2 -and $i + 1 -lt $list.Count; $k++) { $keep.Add($list[++$i]) }
      continue
    }
    $name = ($a -split '=', 2)[0]
    if ($name -ceq $portOption) {
      $text = ''
      if ($a.Contains('=')) { $text = $a.Substring($name.Length + 1) }
      elseif ($i + 1 -lt $list.Count) { $text = $list[++$i] }
      $n = 0
      if (-not [int]::TryParse($text, [ref]$n) -or $n -lt 1 -or $n -gt 65535) {
        throw "$portOption needs a port number (1-65535), not '$text'."
      }
      if ($script:Port -ne 0 -and $script:Port -ne $n) { throw "-Port $($script:Port) and $portOption $n name different ports." }
      $script:Port = $n
    } elseif ($refused -and $refused.ContainsKey($name)) {
      throw "$name is set by apksim.ps1 ($($refused[$name]))."
    } else {
      $keep.Add($a)
    }
  }
  return , $keep.ToArray()
}

# One argument: an output option's value is created and translated, an existing path is mounted, the rest is untouched.
# Both operands of -e (a key and a value) are passed as typed: a key named like a folder here is still a key.
function Convert-Arguments([string[]]$list) {
  $out = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $list.Count; $i++) {
    $a = $list[$i]
    if ($a -cin '-e','--es','--ez') {
      $out.Add($a)
      for ($k = 0; $k -lt 2 -and $i + 1 -lt $list.Count; $k++) { $out.Add($list[++$i]) }
      continue
    }
    if ($LiteralOptions -ccontains $a) {   # also after a '--': the operand follows its option wherever that is
      $out.Add($a)
      if ($i + 1 -lt $list.Count) { $out.Add($list[++$i]) }
      continue
    }
    if ($a.StartsWith('-')) {
      $eq = $a.IndexOf('=')
      if ($eq -gt 0 -and ($OutputOptions -contains $a.Substring(0, $eq))) {
        # The launcher takes --shot FILE only, not --shot=FILE: two arguments.
        $out.Add($a.Substring(0, $eq))
        $out.Add((Convert-Output $a.Substring($eq + 1)))
      } else {
        $out.Add($a)
      }
      if ($OutputOptions -contains $a -and $i + 1 -lt $list.Count) { $out.Add((Convert-Output $list[++$i])) }
      continue
    }
    $out.Add((Convert-Input $a))
  }
  return , $out.ToArray()
}

function Invoke-Docker([string[]]$DockerArgs) {
  & $Docker @DockerArgs
  exit $LASTEXITCODE
}

function New-RunArgs([string[]]$Extra, [string[]]$AppArgs, [string]$Entrypoint, [switch]$ReadOnlyWork) {
  $work = if ($ReadOnlyWork) { "${Cwd}:/work:ro" } else { "${Cwd}:/work" }
  $a = @('run', '--rm', '--init', '-v', $work, '-v', "${CacheVolume}:${CacheMount}")
  # A writable /work holds this script when it is run from the folder: put a read-only mount over the file.
  if (-not $ReadOnlyWork -and (Test-Under $ScriptFull)) { $a += @('-v', "${ScriptFull}:$(Get-ContainerRelative $ScriptFull):ro") }
  foreach ($m in $script:Mounts.GetEnumerator()) { $a += @('-v', "$($m.Key):$($m.Value):ro") }
  $a += $Extra
  if ($Entrypoint) { $a += @('--entrypoint', $Entrypoint) }
  $a += $Image
  $a += $AppArgs
  return $a
}

$Tail = @($Rest | Select-Object -Skip 1)

switch ($Cmd) {
  'pull' { Invoke-Docker @('pull', $Image) }
  'shell' { Invoke-Docker (New-RunArgs @('-it') @() 'bash') }

  'serve' {
    $Tail = Resolve-ManagedOptions 'serve' $Tail
    if ($Port -eq 0) { $Port = 8080 }
    $state = Join-Path $env:LOCALAPPDATA 'apksim'
    New-Item -ItemType Directory -Force -Path $state | Out-Null
    $tokenFile = Join-Path $state 'serve-token'
    if (-not (Test-Path $tokenFile)) {
      $bytes = New-Object byte[] 24
      [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
      [IO.File]::WriteAllText($tokenFile, (($bytes | ForEach-Object { $_.ToString('x2') }) -join ''))
    }
    $token = (Get-Content -LiteralPath $tokenFile -TotalCount 1).Trim()
    $serveArgs = @('serve', '--bind', '0.0.0.0', '--port', "$Port", '--token', '/state/serve-token')
    if ($Apps) { $serveArgs += @('--apps', (Convert-Input $Apps)) }
    $serveArgs += Convert-Arguments $Tail
    $extra = @('-p', "127.0.0.1:${Port}:${Port}", '-v', "${state}:/state:ro")
    Write-Host "apksim serve: http://127.0.0.1:$Port/?token=$token"
    if (-not $env:APKSIM_NO_BROWSER) {
      Start-Job -ScriptBlock { param($u) Start-Sleep 6; Start-Process $u } -ArgumentList "http://127.0.0.1:$Port/?token=$token" | Out-Null
    }
    # Read-only: serve needs to read the catalog from here, and an app it runs must not be able to write to this folder.
    Invoke-Docker (New-RunArgs $extra $serveArgs $null -ReadOnlyWork)
  }

  'instrument' {
    $conv = Convert-Arguments $Tail
    Invoke-Docker (New-RunArgs @() $conv 'instrument.py')
  }

  'control' {
    $Tail = Resolve-ManagedOptions 'control' $Tail
    if ($Port -eq 0) { $Port = 7400 }
    $conv = Convert-Arguments $Tail
    $extra = @('-p', "127.0.0.1:${Port}:${Port}")
    Invoke-Docker (New-RunArgs $extra (@('--control', "$Port", '--control-bind', '0.0.0.0') + $conv) $null)
  }

  default {
    $conv = Convert-Arguments @($Rest)
    Invoke-Docker (New-RunArgs @() $conv $null)
  }
}
