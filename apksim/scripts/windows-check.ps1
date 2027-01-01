<#
.SYNOPSIS
  Checks apksim.ps1's argument handling against a stand-in for docker (no Docker needed).

.DESCRIPTION
  The stand-in answers `info` and writes every other call's arguments, one per line, to a log. Each case runs
  apksim.ps1 in a temporary folder and compares the arguments it would have given docker: -e, -v and -- reach apksim
  unchanged (from -File, and from -Command with the quoted form a prompt needs), both operands of -e stay literal when
  they name a local file or folder, outputs that do not exist yet are translated with their parent folder created,
  folders outside the current one are mounted read-only, `serve` mounts the current folder read-only, the wrapper itself
  is mounted read-only inside a writable one, a port given in apksim's own form (--port, --control) is the one port, and
  options the wrapper sets for itself (--bind, --token, --control-bind) are refused. Each case can fail: a wrong
  expectation makes the script exit 1. On Windows with a JDK, a Java probe checks the local launch before art.jar is built.
  Run: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows-check.ps1   (or pwsh -File ...)
#>
$ErrorActionPreference = 'Stop'
$Script = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\apksim.ps1')).ProviderPath
$Temp = [IO.Path]::GetTempPath()
if ($IsMacOS) {
  # A child process sees the physical working directory (/private/var when TMPDIR starts with /var).
  Push-Location -LiteralPath $Temp
  try { $Temp = & /bin/pwd -P } finally { Pop-Location }
}
$Work = Join-Path $Temp ("apksim-windows-check-" + [guid]::NewGuid().ToString('N'))
$Outside = Join-Path $Work 'outside'
$Cwd = Join-Path $Work 'cwd'
New-Item -ItemType Directory -Force -Path $Outside, $Cwd | Out-Null
$Cwd = (Resolve-Path $Cwd).ProviderPath
$Outside = (Resolve-Path $Outside).ProviderPath

$Stub = Join-Path $Work 'docker-stub.ps1'
$Log = Join-Path $Work 'docker.log'
Set-Content -LiteralPath $Stub -Value @'
if ($args.Count -gt 0 -and $args[0] -eq 'info') { exit 0 }
[IO.File]::WriteAllLines($env:APKSIM_STUB_LOG, [string[]]$args)
exit 0
'@
$env:APKSIM_DOCKER = $Stub
$env:APKSIM_STUB_LOG = $Log
$env:APKSIM_NO_BROWSER = '1'
$env:APKSIM_IMAGE = 'img:test'
$env:APKSIM_CACHE_VOLUME = 'vol'
$env:LOCALAPPDATA = Join-Path $Work 'localappdata'
$HostExe = (Get-Process -Id $PID).Path

# Each case runs in a child process: a call from this script with an array would not be parsed as a command line, and
# that is where PowerShell takes -e, -v and -- for its own parameters. -File is how a script is run from cmd or CI;
# -Command is a prompt's `& .\apksim.ps1 ...`, which PowerShell parses itself (an unquoted a.B,c.D is a list, a bare --
# is dropped), so its cases quote what a prompt needs.
function Invoke-Script([string[]]$a, [string]$path) {
  $ErrorActionPreference = 'Continue'   # a child's stderr is output here, not an error
  $out = & $HostExe -NoProfile -ExecutionPolicy Bypass -File $path @a 2>&1 | Out-String
  return [pscustomobject]@{ Code = $LASTEXITCODE; Output = $out }
}
function Invoke-CommandLine([string]$text) {
  $ErrorActionPreference = 'Continue'
  $out = & $HostExe -NoProfile -ExecutionPolicy Bypass -Command $text 2>&1 | Out-String
  return [pscustomobject]@{ Code = $LASTEXITCODE; Output = $out }
}

Set-Content -LiteralPath (Join-Path $Cwd 'app.apk') -Value 'x'
Set-Content -LiteralPath (Join-Path $Cwd 'test.apk') -Value 'x'
Set-Content -LiteralPath (Join-Path $Outside 'other.apk') -Value 'x'
# Names that are also -e's key and a value the tests use: an operand that matches them must stay as typed.
New-Item -ItemType Directory -Force -Path (Join-Path $Cwd 'class'), (Join-Path $Cwd 'tablet'), (Join-Path $Cwd 'offline') | Out-Null
$Copy = Join-Path $Cwd 'apksim.ps1'
Copy-Item -LiteralPath $Script -Destination $Copy

$fails = 0
function Remove-Log { if (Test-Path $Log) { Remove-Item $Log } }

function Test-Run([string]$name, $r, [string[]]$expectTail, [scriptblock]$extra) {
  if ($r.Code -ne 0) { Write-Host "FAIL $name : exit $($r.Code)`n  $($r.Output.Trim())"; $script:fails++; return }
  if (-not (Test-Path $Log)) { Write-Host "FAIL $name : docker was not called"; $script:fails++; return }
  $got = @(Get-Content -LiteralPath $Log)
  $tail = @($got | Select-Object -Last $expectTail.Count)
  if (($tail -join "`n") -ne ($expectTail -join "`n")) {
    Write-Host "FAIL $name`n  expected tail: $($expectTail -join ' | ')`n  got:           $($got -join ' | ')"
    $script:fails++
    return
  }
  if ($extra -and -not (& $extra $got)) { Write-Host "FAIL $name : extra check`n  got: $($got -join ' | ')"; $script:fails++; return }
  Write-Host "ok   $name"
}

function Invoke-Case([string]$name, [string[]]$scriptArgs, [string[]]$expectTail, [scriptblock]$extra = $null, [string]$path = $Script) {
  Remove-Log
  Push-Location $Cwd
  $r = Invoke-Script $scriptArgs $path
  Pop-Location
  Test-Run $name $r $expectTail $extra
}

function Invoke-CommandCase([string]$name, [string]$text, [string[]]$expectTail, [scriptblock]$extra = $null) {
  Remove-Log
  Push-Location $Cwd
  $r = Invoke-CommandLine $text
  Pop-Location
  Test-Run $name $r $expectTail $extra
}

# A refusal: a non-zero exit, a message that names the problem, and docker never called.
function Invoke-Refused([string]$name, [string[]]$scriptArgs, [string]$like) {
  Remove-Log
  Push-Location $Cwd
  $r = Invoke-Script $scriptArgs $Script
  Pop-Location
  if (($r.Code -ne 0) -and ($r.Output -like $like) -and -not (Test-Path $Log)) { Write-Host "ok   $name" }
  else { Write-Host "FAIL $name : exit $($r.Code), docker called: $(Test-Path $Log)`n  $($r.Output.Trim())"; $script:fails++ }
}

function Test-Entrypoint($g) { $i = [array]::IndexOf($g, '--entrypoint'); return ($i -ge 0 -and $g[$i + 1] -eq 'instrument.py') }
function Get-Volumes($g) { for ($i = 0; $i -lt $g.Count; $i++) { if ($g[$i] -eq '-v') { $g[$i + 1] } } }

# 1. -e, -v and -- are not taken by PowerShell (the folder `class` is there: -e's key is not a path)
Invoke-Case 'instrument keeps -e' @('instrument', 'app.apk', 'test.apk', '-e', 'class', 'a.B#m') `
  @('img:test', '/work/app.apk', '/work/test.apk', '-e', 'class', 'a.B#m')
Invoke-Case 'string extra keeps literal directory' @('--es', 'name', 'class', 'app.apk') `
  @('img:test', '--es', 'name', 'class', '/work/app.apk')
Invoke-Case 'keeps -v and -d' @('app.apk', '-v', '-d') @('img:test', '/work/app.apk', '-v', '-d')
Invoke-Case 'keeps --' @('instrument', 'app.apk', 'test.apk', '--', '--device', 'tablet') `
  @('img:test', '/work/app.apk', '/work/test.apk', '--', '--device', 'tablet')

# 2. outputs that do not exist yet
Invoke-Case '--shot out\app.png' @('--headless', '--shot', 'out\app.png', 'app.apk') `
  @('img:test', '--headless', '--shot', '/work/out/app.png', '/work/app.apk') { param($g) Test-Path (Join-Path $Cwd 'out') }
Invoke-Case '--xml deep\dir\junit.xml' @('instrument', 'app.apk', 'test.apk', '--xml', 'deep\dir\junit.xml') `
  @('img:test', '/work/app.apk', '/work/test.apk', '--xml', '/work/deep/dir/junit.xml') { param($g) Test-Path (Join-Path $Cwd 'deep\dir') }
Invoke-Case '--shot=out2\a.png is split in two' @('--shot=out2\a.png', 'app.apk') `
  @('img:test', '--shot', '/work/out2/a.png', '/work/app.apk') { param($g) Test-Path (Join-Path $Cwd 'out2') }
Invoke-Case 'absolute output under cwd' @('--shot', (Join-Path $Cwd 'abs\a.png'), 'app.apk') `
  @('img:test', '--shot', '/work/abs/a.png', '/work/app.apk')

# 3. a folder outside the current one is mounted read-only, and an output outside is refused
$mount = "${Outside}:/mnt/1:ro"
Invoke-Case 'outside APK mounted :ro' @((Join-Path $Outside 'other.apk')) @('img:test', '/mnt/1/other.apk') `
  { param($g) ($g -contains $mount) -and -not ($g -contains "${Outside}:/mnt/1") }
Invoke-Refused 'output outside the current folder is refused' @('--shot', (Join-Path $Outside 'x.png'), 'app.apk') '*outside the current folder*'

Invoke-Refused 'relative output outside the current folder is refused' @('--shot', '..\outside\x.png', 'app.apk') '*outside the current folder*'

# the current folder is the only read-write mount
Invoke-Case 'cwd is the only rw mount' @('app.apk') @('img:test', '/work/app.apk') {
  param($g) @(Get-Volumes $g | Where-Object { $_ -notmatch ':ro$' }).Count -eq 2 }

# -Port and -Apps are read here, and only here
Invoke-Case 'control -Port' @('control', 'app.apk', '-Port', '7411') `
  @('img:test', '--control', '7411', '--control-bind', '0.0.0.0', '/work/app.apk') { param($g) $g -contains '127.0.0.1:7411:7411' }
Invoke-Case 'serve -Apps -Port, token read-only' @('serve', '-Apps', (Join-Path $Outside 'other.apk'), '-Port', '8099') `
  @('img:test', 'serve', '--bind', '0.0.0.0', '--port', '8099', '--token', '/state/serve-token', '--apps', '/mnt/1/other.apk') `
  { param($g) ($g -contains '127.0.0.1:8099:8099') -and ($g | Where-Object { $_ -match ':/state:ro$' }) }

# 4. from a prompt (-Command): the quoted form arrives intact, with the entrypoint instrument.py
$instrumentTail = @('img:test', '/work/app.apk', '/work/test.apk', '-e', 'class', 'a.B,c.D', '--', '--device', 'tablet')
Invoke-CommandCase '-Command: quoted a.B,c.D and -- reach instrument.py' `
  "& '$Script' instrument app.apk test.apk -e class 'a.B,c.D' '--' --device tablet" $instrumentTail { param($g) Test-Entrypoint $g }
Invoke-Case '-File: a.B,c.D and -- need no quoting' @('instrument', 'app.apk', 'test.apk', '-e', 'class', 'a.B,c.D', '--', '--device', 'tablet') `
  $instrumentTail { param($g) Test-Entrypoint $g }
Invoke-CommandCase '-Command: --shot out3\a.png is translated' "& '$Script' --headless --shot out3\a.png app.apk" `
  @('img:test', '--headless', '--shot', '/work/out3/a.png', '/work/app.apk') { param($g) Test-Path (Join-Path $Cwd 'out3') }
Invoke-CommandCase '-Command: -v and -d reach apksim' "& '$Script' app.apk -v -d" @('img:test', '/work/app.apk', '-v', '-d')

# 5. both operands of -e stay literal, also when they name something here (the folder class, the file app.apk)
Invoke-Case '-e operands that match local paths stay literal' `
  @('instrument', 'app.apk', 'test.apk', '-e', 'class', 'class', '-e', 'package', 'app.apk') `
  @('img:test', '/work/app.apk', '/work/test.apk', '-e', 'class', 'class', '-e', 'package', 'app.apk') `
  { param($g) -not ($g | Where-Object { $_ -like '/mnt/*' -or $_ -eq '/work/class' }) }

# 5b. the operand of an option that takes a word or a pattern is literal: a folder named tablet here is not a mount, and
# a backslash in a regex is not a path separator (id=\d+ was /work/id=/d+, and the failure bundles kept the text)
$notPath = { param($g) -not ($g | Where-Object { $_ -like '/mnt/*' -or $_ -eq '/work/tablet' -or $_ -like '/work/id=*' -or $_ -like '/work/com/*' }) }
$bundleHead = @('img:test', '/work/app.apk', '/work/test.apk', '--bundles', 'results', '--')
Invoke-Case '--bundles-redact tablet stays literal (a folder tablet is here)' `
  @('instrument', 'app.apk', 'test.apk', '--bundles', 'results', '--', '--bundles-redact', 'tablet') `
  ($bundleHead + @('--bundles-redact', 'tablet')) $notPath
Invoke-Case '--bundles-redact id=\d+ stays literal' `
  @('instrument', 'app.apk', 'test.apk', '--bundles', 'results', '--', '--bundles-redact', 'id=\d+') `
  ($bundleHead + @('--bundles-redact', 'id=\d+')) $notPath
Invoke-Case '--isolate-classes com\.example\.SlowTest stays literal' `
  @('instrument', 'app.apk', 'test.apk', '--isolate-classes', 'com\.example\.SlowTest') `
  @('img:test', '/work/app.apk', '/work/test.apk', '--isolate-classes', 'com\.example\.SlowTest') $notPath
Invoke-Case '--network-profile offline stays literal even with an offline folder' `
  @('instrument', 'app.apk', 'test.apk', '--', '--network-profile', 'offline') `
  @('img:test', '/work/app.apk', '/work/test.apk', '--', '--network-profile', 'offline') $notPath
Invoke-Case '--device tablet stays literal (a folder tablet is here)' @('instrument', 'app.apk', 'test.apk', '--', '--device', 'tablet') `
  @('img:test', '/work/app.apk', '/work/test.apk', '--', '--device', 'tablet') $notPath
Invoke-CommandCase '-Command: patterns and device after the quoted separator, --xml still translated' `
  "& '$Script' instrument app.apk test.apk --xml out4\junit.xml --isolate-classes 'com\.example\.SlowTest' '--' --bundles-redact 'id=\d+' --bundles-redact tablet --device tablet" `
  @('img:test', '/work/app.apk', '/work/test.apk', '--xml', '/work/out4/junit.xml', '--isolate-classes', 'com\.example\.SlowTest', '--', '--bundles-redact', 'id=\d+', '--bundles-redact', 'tablet', '--device', 'tablet') `
  { param($g) (& $notPath $g) -and (Test-Path (Join-Path $Cwd 'out4')) }

# 6. one port: apksim's own form is the wrapper's -Port; what the wrapper sets for itself is refused
$serve9000 = @('img:test', 'serve', '--bind', '0.0.0.0', '--port', '9000', '--token', '/state/serve-token')
$onePort = { param($g) ($g -contains '127.0.0.1:9000:9000') -and -not ($g -contains '127.0.0.1:8080:8080') -and (@($g | Where-Object { $_ -eq '--port' }).Count -eq 1) }
Invoke-Case 'serve --port N is -Port N' @('serve', '--port', '9000') $serve9000 $onePort
Invoke-Case 'serve --port=N is -Port N' @('serve', '--port=9000') $serve9000 $onePort
Invoke-Case 'serve -Port N and --port N agree' @('serve', '-Port', '9000', '--port', '9000') $serve9000 $onePort
Invoke-Refused 'serve -Port and --port name different ports' @('serve', '-Port', '9100', '--port', '9200') '*different ports*'
Invoke-Case 'serve -Port twice with the same port' @('serve', '-Port', '9000', '-Port', '9000') $serve9000 $onePort
Invoke-Refused 'serve -Port twice with different ports' @('serve', '-Port', '9000', '-Port', '9100') '*different ports*'
Invoke-Refused 'serve -Apps twice' @('serve', '-Apps', 'app.apk', '-Apps', 'test.apk') '*-Apps*once*'
Invoke-Case 'serve -Apps and --apps are two catalogs' @('serve', '-Apps', (Join-Path $Outside 'other.apk'), '--apps', 'app.apk') `
  @('img:test', 'serve', '--bind', '0.0.0.0', '--port', '8080', '--token', '/state/serve-token', '--apps', '/mnt/1/other.apk', '--apps', '/work/app.apk')
Invoke-Refused 'serve --port without a number' @('serve', '--port') '*port*number*'
Invoke-Refused 'serve --port abc' @('serve', '--port', 'abc') '*port*number*'
Invoke-Refused 'serve --bind' @('serve', '--bind', '127.0.0.1') '*--bind*'
Invoke-Refused 'serve --token=x' @('serve', '--token=x') '*--token*'
Invoke-Case 'control --control N is -Port N' @('control', '--control', '7500', 'app.apk') `
  @('img:test', '--control', '7500', '--control-bind', '0.0.0.0', '/work/app.apk') `
  { param($g) ($g -contains '127.0.0.1:7500:7500') -and -not ($g -contains '127.0.0.1:7400:7400') -and (@($g | Where-Object { $_ -eq '--control' }).Count -eq 1) }
Invoke-Refused 'control --control-bind' @('control', '--control-bind', '1.2.3.4', 'app.apk') '*--control-bind*'

# 7. what an app in the container can reach: serve's folder is read-only, the wrapper is read-only inside a writable one
Invoke-Case 'serve mounts the current folder read-only' @('serve') `
  @('img:test', 'serve', '--bind', '0.0.0.0', '--port', '8080', '--token', '/state/serve-token') `
  { param($g) $v = @(Get-Volumes $g); ($v -contains "${Cwd}:/work:ro") -and -not ($v -contains "${Cwd}:/work") }
Invoke-Case 'wrapper inside the current folder is mounted read-only' @('app.apk') @('img:test', '/work/app.apk') `
  { param($g) $v = @(Get-Volumes $g); ($v -contains "${Cwd}:/work") -and ($v -contains "${Copy}:/work/apksim.ps1:ro") } -path $Copy
Invoke-Case 'no wrapper mount when it is outside the current folder' @('app.apk') @('img:test', '/work/app.apk') `
  { param($g) -not (@(Get-Volumes $g) | Where-Object { $_ -like '*apksim.ps1*' }) }

# 8. Keep Docker-only arguments literal. Only an explicit launch can leave Docker.
Invoke-Case 'extra named --engine does not start a local process' `
  @('instrument', 'app.apk', 'test.apk', '-e', '--engine', 'art') `
  @('-e', '--engine', 'art') { param($g) Test-Entrypoint $g }
Invoke-Case 'intent extra named --engine stays in Docker' @('--headless', '--es', '--engine', 'art', 'app.apk') `
  @('--headless', '--es', '--engine', 'art', '/work/app.apk')
Invoke-Refused 'control cannot launch translated native code' `
  @('control', '--engine', 'art', '--allow-native', 'app.apk') '*plain launch*'
Invoke-Refused 'control subcommand with local engine' @('control', '--engine', 'art', 'app.apk') '*plain launch*'
Remove-Log
Push-Location $Cwd
$r = Invoke-Script @('--headless', '--engine', 'art', 'app.apk') $Copy
Pop-Location
if ($r.Code -ne 2 -or $r.Output -notlike '*build-art.ps1*' -or (Test-Path $Log)) {
  Write-Host "FAIL unbuilt engine: exit $($r.Code), docker called: $(Test-Path $Log)`n  $($r.Output.Trim())"
  $fails++
} else { Write-Host 'ok   unbuilt local engine never falls back to Docker' }

# 9. Source-file mode makes Java report the remaining arguments, including the unexpanded native
# options file, without a built engine. Keep the Unicode directory name out of java.exe's ANSI argv.
$probeJdk = if ($env:APKSIM_JDK) { $env:APKSIM_JDK } else { $env:JAVA_HOME }
$probeJava = if ($probeJdk) { [IO.Path]::Combine($probeJdk, 'bin', 'java.exe') } else { 'java.exe' }
$probeExe = Get-Command $probeJava -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($env:OS -eq 'Windows_NT' -and $probeExe -and $probeExe.FileVersionInfo.FileMajorPart -ge 17) {
  $dir = Join-Path $Work ('apps [1] ' + [char]0x65e5)
  New-Item -ItemType Directory -Path $dir, "$Cwd\art", "$Cwd\work" | Out-Null
  Set-Content -LiteralPath "$Cwd\work\art.jar" -Value ''
  Set-Content -LiteralPath "$Cwd\art\jvm.options" -Encoding ascii -Value '-XX:TieredStopAtLevel=1', 'Probe.java'
  Set-Content -LiteralPath "$dir\Probe.java" -Encoding ascii -Value @'
import java.nio.file.*;
class Probe {
  public static void main(String[] args) throws Exception {
    Files.write(Path.of("argv.txt"), java.util.List.of(args));
  }
}
'@
  Copy-Item -LiteralPath "$PSScriptRoot\..\testapks\arm64-fixture\arm64-fixture.apk" -Destination "$dir\arm [2].apk"
  Push-Location -LiteralPath $dir
  $r = Invoke-Script @('--engine', 'art', '--headless', '--es', 'value', '--no-native', 'arm [2].apk') $Copy
  Pop-Location
  $argv = "$dir\argv.txt"
  if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $argv) -or
      (Get-Content -LiteralPath $argv -Encoding UTF8) -cnotcontains "@$Cwd\art\jvm-native.options") {
    Write-Host "FAIL implicit ARM64 from a literal working directory: $($r.Output)"
    $fails++
  } else { Write-Host 'ok   implicit ARM64 from a literal working directory' }

  # Supply the values inside the child so the parent shell cannot drop or unquote them first.
  $env:APKSIM_TEST_DIR = $dir
  $env:APKSIM_TEST_TEXT = 'say "two words" and \"more\"'
  Push-Location -LiteralPath $Work
  $r = Invoke-CommandLine @'
Set-Location -LiteralPath $env:APKSIM_TEST_DIR
& ..\cwd\apksim.ps1 --engine art --headless --no-native --es x --allow-native --es y $env:APKSIM_TEST_TEXT --es z '' --es path 'a b\' 'arm [2].apk'
exit $LASTEXITCODE
'@
  Pop-Location
  $got = @(Get-Content -LiteralPath $argv -Encoding UTF8 -ErrorAction SilentlyContinue)
  $tail = @('--engine', 'art', '--headless', '--no-native', '--es', 'x', '--allow-native',
            '--es', 'y', $env:APKSIM_TEST_TEXT, '--es', 'z', '', '--es', 'path', 'a b\', 'arm [2].apk')
  if ($r.Code -ne 0 -or $got -ccontains "@$Cwd\art\jvm-native.options" -or
      ($got[-$tail.Count..-1] -join "|") -cne ($tail -join "|")) {
    Write-Host "FAIL local argument boundaries: $($r.Output) $($got -join ' | ')"
    $fails++
  } else { Write-Host 'ok   local argument boundaries' }
}

Remove-Item -Recurse -Force $Work
if ($fails) { Write-Host "$fails failed"; exit 1 }
Write-Host 'all passed'
# The final negative test expects a nonzero process status. Do not propagate that status to Actions.
exit 0
