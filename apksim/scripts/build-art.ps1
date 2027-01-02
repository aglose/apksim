# Build the optional standalone interpreter using only a JDK. Keep the normal runtime off its class path.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$suffix = if ($env:OS -eq 'Windows_NT') { '.exe' } else { '' }
$javac = "javac$suffix"
$jar = "jar$suffix"
$java = "java$suffix"
$jdk = if ($env:APKSIM_JDK) { $env:APKSIM_JDK } else { $env:JAVA_HOME }
if (-not $jdk -and (Get-Command $javac -CommandType Application -ErrorAction SilentlyContinue)) {
  # Oracle's javapath can supply javac and java but leave jar pointing at an older JDK.
  # Settings go to stderr, which Windows PowerShell treats as errors when redirected.
  $settings = & { $ErrorActionPreference = 'Continue'; & $javac '-J-XshowSettings:properties' -version 2>&1 }
  foreach ($line in $settings) {
    if ($line -match '^\s*java\.home = (.+)$') { $jdk = $Matches[1]; break }
  }
}
if ($jdk) {
  $javac = Join-Path $jdk "bin/$javac"
  $jar = Join-Path $jdk "bin/$jar"
  $java = Join-Path $jdk "bin/$java"
}
foreach ($tool in $javac, $jar, $java) {
  if (-not (Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue)) {
    throw "Missing $tool. Set JAVA_HOME or put a JDK 17 or newer on PATH."
  }
}

$work = Join-Path $root 'work'
$scratch = Join-Path $work ('art-build-' + [guid]::NewGuid().ToString('N'))
$classes = Join-Path $scratch 'classes'
$out = Join-Path $work 'art.jar'
$new = Join-Path $scratch 'art.jar'
$sources = @(Get-ChildItem -LiteralPath (Join-Path $root 'art/src') -Recurse -Filter '*.java' -File |
             Select-Object -ExpandProperty FullName)
New-Item -ItemType Directory -Force -Path $classes | Out-Null
try {
  # Guest memory, the standby shutdown hook and update verification use the JDK's own classes. --release hides them, so
  # those files are built apart.
  $raw = Get-ChildItem -LiteralPath (Join-Path $root 'art/raw') -Filter '*.java' -File | Select-Object -ExpandProperty FullName
  & $javac '-J-XX:TieredStopAtLevel=1' -source 17 -target 17 '-Xlint:-options' -encoding UTF-8 --add-exports 'java.base/jdk.internal.misc=ALL-UNNAMED' `
    --add-exports 'java.base/jdk.internal.access=ALL-UNNAMED' `
    --add-exports 'java.base/sun.security.pkcs=ALL-UNNAMED' --add-exports 'java.base/sun.security.x509=ALL-UNNAMED' `
    --add-exports 'java.base/sun.nio.ch=ALL-UNNAMED' -d $classes @raw
  if ($LASTEXITCODE -ne 0) { throw 'Compilation of the JDK adapters failed.' }
  # The full list of source paths can exceed CreateProcess's 32K limit. javac treats
  # backslashes inside quotes as escapes. Keep the checkout path out of the file so
  # a non-ASCII home directory works even with JDK 17's system code page.
  $list = Join-Path $scratch 'sources.txt'
  $sources | ForEach-Object { '"' + $_.Substring($root.Length + 1).Replace('\', '/') + '"' } |
    Set-Content -LiteralPath $list -Encoding ascii
  Push-Location -LiteralPath $root
  try {
    & $javac '-J-XX:TieredStopAtLevel=1' --release 17 -encoding UTF-8 -classpath $classes -d $classes '@art/src/runtime-sources.args' "@$list"
  } finally {
    Pop-Location
  }
  if ($LASTEXITCODE -ne 0) { throw 'Compilation of the local DEX interpreter failed.' }
  if ((& $javac -version) -match 'javac\s+(\d+)' -and [int]$Matches[1] -ge 22) {
    $ffm = Get-ChildItem -LiteralPath (Join-Path $root 'art/ffm') -Filter '*.java' -File | Select-Object -ExpandProperty FullName
    & $javac '-J-XX:TieredStopAtLevel=1' --release 22 -encoding UTF-8 -classpath $classes -d $classes @ffm
    if ($LASTEXITCODE -ne 0) { throw 'Compilation of the foreign API adapters failed.' }
  } else {
    Write-Host 'JDK 22+ needed for SQLite support, building without SQLite.'
  }
  $manifest = Join-Path $scratch 'manifest'
  Set-Content -LiteralPath $manifest -Encoding ascii -Value 'Add-Exports: java.base/jdk.internal.misc java.base/jdk.internal.access java.base/sun.security.pkcs java.base/sun.security.x509 java.base/sun.nio.ch'
  # The platform's files one by one, so that the engine reads those an app uses and holds none.
  Copy-Item -Path (Join-Path $root 'art/res/*') -Destination $classes -Recurse -Force
  Copy-Item -Path (Join-Path $root 'runtime/src/main/resources/dev/apksim/compat-table.tsv') -Destination (Join-Path $classes 'dev/apksim/compat-table.tsv') -Force
  $skinsDir = Join-Path $root 'runtime/src/main/resources/dev/apksim/skins'
  if (Test-Path -LiteralPath $skinsDir) {
    Copy-Item -Path $skinsDir -Destination (Join-Path $classes 'dev/apksim/skins') -Recurse -Force
  }
  $res = Join-Path $classes 'dev/apksim/art'
  $framework = Join-Path $res 'framework'
  New-Item -ItemType Directory -Force -Path $framework | Out-Null
  Push-Location -LiteralPath $framework
  try {
    & $jar --extract --file (Join-Path $root 'art/res/dev/apksim/art/framework.zip')
  } finally {
    Pop-Location
  }
  if ($LASTEXITCODE -ne 0) { throw 'Unpacking the platform files failed.' }
  Remove-Item -LiteralPath (Join-Path $res 'framework.zip')
  # The app a standby launches before anybody asks for one (Standby.java).
  Copy-Item -LiteralPath (Join-Path $root 'testapks/view-fixture/view-fixture.apk') -Destination (Join-Path $res 'warm-up.apk') -Force
  # The classes for the calls that apps have in common.
  & $java '-XX:TieredStopAtLevel=1' -cp $classes dev.apksim.art.CallShapes $classes
  if ($LASTEXITCODE -ne 0) { throw 'Writing the call classes failed.' }
  & $jar --create --file $new --manifest $manifest --main-class dev.apksim.art.Main -C $classes .
  if ($LASTEXITCODE -ne 0) { throw 'Creating art.jar failed.' }
  # Single pictures are read from the middle of this font, and the other two are mapped (JarFiles.java), so all are stored as they are.
  & $jar --update --no-compress --file $new -C $classes dev/apksim/art/fonts/NotoColorEmoji.ttf -C $classes dev/apksim/art/kit.dex -C $classes dev/apksim/art/framework/resources.arsc -C $classes dev/apksim/art/platform.txt
  if ($LASTEXITCODE -ne 0) { throw 'Storing the large files failed.' }
  # Do not put the service plugin adapter on the interpreter's class path.
  $adapter = Join-Path $scratch 'adapter'
  $pluginSources = foreach ($dir in 'art/plugin', 'runtime/src/main/java/dev/apksim/plugin', 'art/kit/src/org/json') {
    Get-ChildItem -LiteralPath (Join-Path $root $dir) -Recurse -Filter '*.java' -File | Select-Object -ExpandProperty FullName
  }
  & $javac '-J-XX:TieredStopAtLevel=1' --release 17 -encoding UTF-8 -cp $classes -d $adapter @pluginSources
  if ($LASTEXITCODE -ne 0) { throw 'Compilation of the service plugin adapter failed.' }
  $bridge = Join-Path $scratch 'art-plugin.jar'
  $api = Join-Path $scratch 'art-plugin-api.jar'
  & $jar --create --file $bridge -C $adapter .
  if ($LASTEXITCODE -ne 0) { throw 'Creating art-plugin.jar failed.' }
  & $jar --create --file $api -C $adapter dev/apksim/plugin
  if ($LASTEXITCODE -ne 0) { throw 'Creating art-plugin-api.jar failed.' }
  Move-Item -Force -LiteralPath $api -Destination $work
  Move-Item -Force -LiteralPath $bridge -Destination $work
  Move-Item -Force -LiteralPath $new -Destination $out
  Write-Host "Built $out"
  # Its classes as this JDK lays them out: less memory for each app, and an earlier first frame. Not needed to run.
  $fixtures = 'keyboard', 'view', 'platform' | ForEach-Object { Join-Path $root "testapks/$_-fixture/$_-fixture.apk" }
  & $java '-XX:TieredStopAtLevel=1' -cp $out dev.apksim.art.ClassArchive (Join-Path $root 'art/jvm.options') @fixtures
  if ($LASTEXITCODE -ne 0) { Write-Warning 'No class archive: apps start slower and use more memory.' }
} finally {
  Remove-Item -Recurse -Force -LiteralPath $scratch
}
