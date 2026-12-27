<#
.SYNOPSIS
  apksim on Windows with the Windows JVM, Windows Sandbox, WSL, the Android SDK or Docker Desktop.

.DESCRIPTION
  .\apksim.ps1 sandbox app.apk                    run the Windows JVM in an offline Windows Sandbox
  .\apksim.ps1 wsl setup                          build apksim inside the default Linux distribution
  .\apksim.ps1 wsl sandbox app.apk                isolated offline Linux capture
  .\apksim.ps1 wsl [options] app.apk              run the Linux engine in WSL
  .\apksim.ps1 sdk --avd NAME app.apk             start a temporary Android SDK emulator
  .\apksim.ps1 sdk --serial emulator-N app.apk    use an existing emulator
  .\apksim.ps1 setup                               build for Windows with Git for Windows and an x64 JDK 24
  .\apksim.ps1 native [options] app.apk            run a trusted APK on the Windows JVM, with a window by default
  .\apksim.ps1 [apksim options] app.apk            run an APK headless (e.g. --exit-after-first-frame --shot out\app.png)
  .\apksim.ps1 serve [-Apps DIR|FILE] [-Port N]    interactive session in your browser (apksim serve)
  .\apksim.ps1 instrument app.apk test.apk [opts]  run an androidTest suite (scripts/instrument.py), JUnit XML via --xml
  .\apksim.ps1 control APK [-Port N]               run an APK with the control channel published on 127.0.0.1
  .\apksim.ps1 pull                                pull the image
  .\apksim.ps1 shell                               shell in the image

  .\apksim.ps1 mcp -Apps DIR                       run the MCP server over stdin/stdout in Docker

  Docker port and catalog options are read here. Every other argument, including -e, -v and --, goes to apksim unchanged (this
  script has no param block, so PowerShell's own common parameters do not match them). From a PowerShell prompt, quote
  what PowerShell would read itself: a.B,c.D is a list and a bare -- is dropped, so write
    .\apksim.ps1 instrument app.apk test.apk -e class 'a.B,c.D' '--' --device tablet
  (powershell -File, and a call from cmd, need no quoting). Both operands of -e stay as typed, also when one names a
  file or folder here, and so does the operand of an option that takes a word, number or pattern (--device,
  --bundles-redact, --isolate-classes...: $LiteralOptions below), also after a '--'.
  The main port: -Port N, `serve --port N` and `control --control N` are the same thing (two different ports are refused).
  control --adb N publishes a separate fixed port on loopback.
  --bind and --token for serve, and --control-bind for control, are set here and refused.

  Environment: APKSIM_IMAGE (default ghcr.io/aglose/apksim:latest; pin a release for CI),
               APKSIM_CACHE_VOLUME (default apksim-cache: translated classes and app data survive between runs),
               APKSIM_DOCKER (default docker; another client, or a stand-in in scripts/windows-check.ps1).
  Paths: the current folder is mounted at /work and the app can write there, so run in a folder that holds only files you
  mean to share. `serve` mounts it read-only. This script, when it is inside the current folder, is mounted read-only
  over itself. An existing file or folder elsewhere has its folder mounted read-only. The values of --shot and --xml
  must be under the current folder (their parent folder is created).
  The Docker backend is headless. Use serve for an interactive view or native for a desktop window.
#>

$ErrorActionPreference = 'Stop'
if ($args.Count -and $args[0] -in @('sdk','wsl','sandbox')) {
  $tail = @($args | Select-Object -Skip 1)
  if ($args[0] -eq 'wsl') {
    $entry = Join-Path $PSScriptRoot 'scripts\wsl.sh'
    $linux = & wsl.exe --exec wslpath -u $entry.Replace('\','/')
    if ($LASTEXITCODE -or -not $linux) { throw 'Start WSL and configure a default Linux distribution first.' }
    & wsl.exe --exec /bin/bash $linux @tail
  } else {
    $helper = if ($args[0] -eq 'sdk') { 'windows-sdk.ps1' } else { 'windows-sandbox.ps1' }
    & (Join-Path $PSScriptRoot "scripts\$helper") @tail
  }
  exit $LASTEXITCODE
}
# Explicit selection matters. An existing Docker invocation must never start running
# APK code directly under the Windows account after an upgrade or a local build.
if ($args.Count -and $args[0] -in @('setup', 'native')) {
  $git = (Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $git) { throw 'Install Git for Windows and add git.exe to PATH.' }
  $bash = Join-Path (Split-Path (Split-Path $git)) 'bin\bash.exe'
  if (-not (Test-Path -LiteralPath $bash)) { throw "Git Bash not found at $bash. Install Git for Windows." }
  $launch = Join-Path $PSScriptRoot 'apksim'
  if ($args[0] -eq 'setup') {
    $launch = Join-Path $PSScriptRoot 'scripts\setup-windows.sh'
  } elseif (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'work\runtime\libandroid_runtime.dll'))) {
    throw 'Windows runtime missing. Run .\apksim.ps1 setup first.'
  }
  $tail = @($args | Select-Object -Skip 1)
  if ($args[0] -eq 'setup') {
    & $bash --noprofile --norc $launch.Replace('\','/') @tail
    exit $LASTEXITCODE
  }

  # Windows has no exec(2). Wait for the old JVM to release its ports and slot,
  # then launch the same arguments with the restart state it left in its private folder.
  $state = if ($env:APKSIM_HOME) { $env:APKSIM_HOME } else { Join-Path $PSScriptRoot 'work' }
  $tmp = Join-Path $state 'tmp'
  $previousScratch = $env:APKSIM_WINDOWS_SCRATCH
  $previousRestart = $env:APKSIM_RESTART
  try {
    do {
      $leaf = 'windows.' + [Guid]::NewGuid().ToString('N')
      $scratch = Join-Path $tmp $leaf
      $scratch = (New-Item -ItemType Directory -Path $scratch -Force).FullName
      $env:APKSIM_WINDOWS_SCRATCH = $leaf
      & $bash --noprofile --norc $launch.Replace('\','/') @tail
      $code = $LASTEXITCODE
      $handoff = Join-Path $scratch 'restart'
      try {
        if ($code -ne 0 -or -not (Test-Path -LiteralPath $handoff -PathType Leaf)) { break }
        $restart = [IO.File]::ReadAllText($handoff)
      } finally {
        # The JVM could not remove DLLs it still had loaded. It has exited now.
        try { [IO.Directory]::Delete($scratch, $true) } catch [IO.IOException] {}
      }
      if ($restart -cnotmatch '\A[a-z0-9=;:.-]{1,400}\z') { throw 'Invalid restart state.' }
      $env:APKSIM_RESTART = $restart
    } while ($true)
  } finally {
    $env:APKSIM_WINDOWS_SCRATCH = $previousScratch
    $env:APKSIM_RESTART = $previousRestart
  }
  exit $code
}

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
  '--timezone', '--activity', '--permissions', '--feature', '--skip-library', '--window', '--network-redact',
  '--network-match', '--network-ignore-query', '--network-ignore-header', '--network-host', '--ignore', '--diff',
  '--shard-label', '--source-prefix', '--order', '--record', '--record-format'
)

# -Port and -Apps are the only arguments read here; everything else is kept as it came.
$Port = 0
$AdbPort = 0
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

$Separator = [IO.Path]::DirectorySeparatorChar
$PathComparison = if ($Separator -eq '\') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
$Cwd = [IO.Path]::GetFullPath((Get-Location).ProviderPath).TrimEnd($Separator)
# This script: inside the current folder it would be reachable from the container, so it is mounted read-only over itself.
$ScriptFull = [IO.Path]::GetFullPath($PSCommandPath)
# Mounts for existing paths outside the current folder: folder on the host -> /mnt/N, read-only.
$script:Mounts = [ordered]@{}

function Test-Under([string]$full) {
  return $full.Equals($Cwd, $PathComparison) -or $full.StartsWith($Cwd + $Separator, $PathComparison)
}

function Get-ContainerRelative([string]$full) {
  if ($full.Equals($Cwd, $PathComparison)) { return '/work' }
  return '/work/' + $full.Substring($Cwd.Length + 1).Replace('\', '/')
}

function Get-FullPath([string]$p) {
  # PowerShell accepts backslashes even on Unix, where System.IO treats them as literal characters.
  $p = $p.Replace([char]'\', $Separator)
  return [IO.Path]::GetFullPath([IO.Path]::Combine($Cwd, $p)).TrimEnd($Separator)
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
    if ($a -ceq '-e') {   # both operands are literal: a key or value is not an option of ours
      $keep.Add($a)
      for ($k = 0; $k -lt 2 -and $i + 1 -lt $list.Count; $k++) { $keep.Add($list[++$i]) }
      continue
    }
    $name = ($a -split '=', 2)[0]
    $adb = $cmd -eq 'control' -and $name -ceq '--adb'
    if ($name -ceq $portOption -or $adb) {
      $text = ''
      if ($a.Contains('=')) { $text = $a.Substring($name.Length + 1) }
      elseif ($i + 1 -lt $list.Count) { $text = $list[++$i] }
      $n = 0
      if (-not [int]::TryParse($text, [ref]$n) -or $n -lt 1 -or $n -gt 65535) {
        throw "$name needs a port number (1-65535), not '$text'."
      }
      if ($adb) {
        if ($script:AdbPort) { throw 'Specify --adb once.' }
        $script:AdbPort = $n
        continue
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
    if ($a -ceq '-e') {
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

  'mcp' {
    if ($Apps) { $Tail = @('--apps', $Apps) + $Tail }
    # JSON-RPC over stdio. A TTY would merge diagnostic messages into stdout.
    $conv = Convert-Arguments $Tail
    Invoke-Docker (New-RunArgs @('-i') (@('mcp') + $conv) $null -ReadOnlyWork)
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
    if ($AdbPort) {
      if ($AdbPort -eq $Port) { throw '--adb and --control must use different ports.' }
      $extra += @('-p', "127.0.0.1:$($AdbPort):$AdbPort")
      $conv = @('--adb', "$AdbPort") + $conv
    }
    Invoke-Docker (New-RunArgs $extra (@('--control', "$Port", '--control-bind', '0.0.0.0') + $conv) $null)
  }

  default {
    $conv = Convert-Arguments @($Rest)
    Invoke-Docker (New-RunArgs @() $conv $null)
  }
}
