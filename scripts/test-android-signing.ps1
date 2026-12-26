[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$GradleHome,
  [Parameter(Mandatory)][string]$JavaHome,
  [Parameter(Mandatory)][string]$ScratchDirectory
)

$ErrorActionPreference = 'Stop'
$sourcePath = Join-Path $PSScriptRoot '../android/app/build.gradle.kts'
$source = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $sourcePath).Path)
if ($source -match 'signingConfigs\.getByName\("debug"\)') {
  throw 'Release build can fall back to the debug signing configuration.'
}
if ($source -notmatch 'signingConfig = signingConfigs\.findByName\("release"\)') {
  throw 'Release build does not use the explicit release signing configuration.'
}

$gradleJar = Join-Path $GradleHome 'lib/gradle-gradle-cli-main-9.3.1.jar'
$java = Join-Path $JavaHome 'bin/java.exe'
if (!(Test-Path -LiteralPath $gradleJar -PathType Leaf) -or
    !(Test-Path -LiteralPath $java -PathType Leaf)) {
  throw 'Point to a local Gradle 9.3.1 distribution and a local JDK.'
}

$scratchParent = (Resolve-Path -LiteralPath (Split-Path -Parent $ScratchDirectory)).Path.TrimEnd('\', '/')
$tempParent = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path.TrimEnd('\', '/')
if ($scratchParent -ne $tempParent -or (Test-Path -LiteralPath $ScratchDirectory)) {
  throw 'ScratchDirectory must be a new direct child of the current temporary directory.'
}
$scratch = New-Item -ItemType Directory -Path $ScratchDirectory
$project = New-Item -ItemType Directory -Path (Join-Path $scratch.FullName 'project')
$gradleUserHome = New-Item -ItemType Directory -Path (Join-Path $scratch.FullName 'gradle-home')
$utf8 = New-Object Text.UTF8Encoding($false)

# Run the same Kotlin configuration and task gate without Android or a signing tool.
$start = $source.IndexOf("`n}", $source.IndexOf('plugins {')) + 2
$end = $source.IndexOf('android {', $start)
if ($start -lt 2 -or $end -lt $start) { throw 'Cannot locate the signing configuration.' }
$imports = ($source -split "`n" | Where-Object { $_ -match '^import ' }) -join "`n"
$configuration = $source.Substring($start, $end - $start)
$fixture = @'
listOf("assembleDebug", "assembleProfile", "assembleRelease", "bundleRelease", "packageRelease", "packageReleaseBundle", "signReleaseBundle").forEach { name ->
    tasks.register(name) { doLast { println("fixture-task-ran") } }
}
'@
[IO.File]::WriteAllText((Join-Path $project.FullName 'settings.gradle.kts'), 'rootProject.name = "signing-fixture"', $utf8)
[IO.File]::WriteAllText((Join-Path $project.FullName 'build.gradle.kts'), "$imports`n$configuration`n$fixture", $utf8)

$properties = Join-Path $project.FullName 'key.properties'
$dummyStore = Join-Path $project.FullName 'fixture-upload.jks'
[IO.File]::WriteAllText($dummyStore, 'fixture; not a real keystore', $utf8)
$fileValues = "storeFile=fixture-upload.jks`nkeyAlias=fixture-upload`nstorePassword=fixture-store-password`nkeyPassword=fixture-key-password`n"
[IO.File]::WriteAllText($properties, $fileValues, $utf8)

function Assert-Gradle {
  param([string]$Label, [string[]]$Tasks, [hashtable]$FixtureEnv, [bool]$Success, [string]$Message)

  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $java
  $psi.WorkingDirectory = $project.FullName
  $psi.Arguments = ('"-Duser.home={0}" -Dorg.gradle.internal.instrumentation.agent=false -jar "{1}" ' +
    '--gradle-user-home "{2}" --offline --no-daemon --no-configuration-cache --console=plain {3}') -f `
    $scratch.FullName, $gradleJar, $gradleUserHome.FullName, ($Tasks -join ' ')
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.EnvironmentVariables.Clear()
  foreach ($entry in @{
    SystemRoot = [Environment]::GetEnvironmentVariable('SystemRoot')
    TEMP = $scratch.FullName
    TMP = $scratch.FullName
    JAVA_HOME = $JavaHome
  }.GetEnumerator()) { $psi.EnvironmentVariables[$entry.Key] = $entry.Value }
  foreach ($entry in $FixtureEnv.GetEnumerator()) { $psi.EnvironmentVariables[$entry.Key] = $entry.Value }
  $process = [Diagnostics.Process]::Start($psi)
  try {
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $output = $stdout.Result + "`n" + $stderr.Result
    if (($process.ExitCode -eq 0) -ne $Success -or !$output.Contains($Message) -or
        $output.Contains('fixture-store-password') -or $output.Contains('fixture-key-password') -or
        (!$Success -and $output.Contains('fixture-task-ran'))) {
      throw "${Label}: unexpected Gradle output or exit code $($process.ExitCode):`n$output"
    }
    Write-Output "${Label}: PASS"
  } finally { $process.Dispose() }
}

$envValues = @{
  AGROHOY_SIGNING_SOURCE = 'env'
  AGROHOY_SIGNING_STORE_FILE = $dummyStore
  AGROHOY_SIGNING_STORE_PASSWORD = 'fixture-store-password'
  AGROHOY_SIGNING_KEY_ALIAS = 'fixture-upload'
  AGROHOY_SIGNING_KEY_PASSWORD = 'fixture-key-password'
}

# Use malformed fixture properties to show a credential-free build never loads them.
[IO.File]::WriteAllText($properties, 'keyAlias=\uZZZZ', $utf8)
Assert-Gradle 'debug/profile ignore unselected file' @('assembleDebug', 'assembleProfile') @{} $true 'fixture-task-ran'
Assert-Gradle 'release APK requires explicit source' @('assembleRelease') @{} $false 'AGROHOY_SIGNING_SOURCE=env or file'
Assert-Gradle 'invalid source blocks direct APK packaging' @('packageRelease') @{AGROHOY_SIGNING_SOURCE='invalid'} $false 'Select AGROHOY_SIGNING_SOURCE=env or file'
Assert-Gradle 'malformed selected file blocks bundle signing' @('signReleaseBundle') @{AGROHOY_SIGNING_SOURCE='file'} $false 'Unable to read the selected release signing source.'
[IO.File]::WriteAllText($properties, $fileValues, $utf8)
Assert-Gradle 'partial env does not fall back to complete file' @('bundleRelease') @{AGROHOY_SIGNING_SOURCE='env'; AGROHOY_SIGNING_KEY_ALIAS='fixture-upload'} $false 'Signing fields are missing'
Assert-Gradle 'complete env opens explicit release task gate' @('bundleRelease') $envValues $true 'fixture-task-ran'
Assert-Gradle 'complete file opens explicit release task gate' @('assembleRelease') @{AGROHOY_SIGNING_SOURCE='file'} $true 'fixture-task-ran'
$envValues.AGROHOY_SIGNING_KEY_ALIAS = 'androiddebugkey'
Assert-Gradle 'explicit debug alias is rejected' @('packageReleaseBundle') $envValues $false 'Debug signing is not permitted'
Write-Output ("Scratch: " + $scratch.FullName)
