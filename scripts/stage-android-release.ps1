param(
    [Parameter(Mandatory = $true)][string]$Apk
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = (Resolve-Path -LiteralPath $Apk).Path
$public = Join-Path $root 'apps/web/public'
$download = Join-Path $public 'Talkie.apk'
$tools = Join-Path 'F:/SDKs/android-sdk' 'build-tools/36.0.0'
$env:JAVA_HOME = 'F:/SDKs/jdk21'

$badging = & (Join-Path $tools 'aapt.exe') dump badging $source
if ($LASTEXITCODE -ne 0) { throw 'Could not read the APK version.' }
$package = $badging | Select-String "^package: name='com.kodofact.talkie' versionCode='([1-9][0-9]*)'"
if (!$package -or !($badging | Select-String "^native-code: .*'arm64-v8a'")) {
    throw 'Expected a Talkie APK that supports ARM64.'
}
$version = [long]$package.Matches[0].Groups[1].Value

$signer = Join-Path $tools 'apksigner.bat'
$new = & $signer verify --print-certs $source
if ($LASTEXITCODE -ne 0) { throw 'The APK signature could not be verified.' }
$old = & $signer verify --print-certs $download
if ($LASTEXITCODE -ne 0 -or ($new | Select-String 'certificate SHA-256 digest').Line -ne ($old | Select-String 'certificate SHA-256 digest').Line) {
    throw 'The APK must use the same signing key as the published app.'
}
$sha256 = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
if ($source -ne (Resolve-Path -LiteralPath $download).Path) {
    Copy-Item -LiteralPath $source -Destination $download
}
if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha256) {
    throw 'The download does not match the signed APK.'
}
$release = [ordered]@{ version = $version; sizeBytes = (Get-Item -LiteralPath $download).Length; sha256 = $sha256 }
$release | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $public 'android-release.json') -Encoding utf8NoBOM
Write-Output "Talkie.apk and release metadata are ready for build $version."
