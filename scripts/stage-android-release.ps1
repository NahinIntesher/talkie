param(
    [Parameter(Mandatory = $true)][string]$Apk,
    [long]$MinimumSupportedBuild,
    [string[]]$NotesEnglish,
    [string[]]$NotesBangla
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = (Resolve-Path -LiteralPath $Apk).Path
$public = Join-Path $root 'apps/web/public'
$download = Join-Path $public 'Talkie.apk'
$manifest = Join-Path $public 'android-release.json'
$apkInfo = Get-Item -LiteralPath $source
if ($apkInfo.Length -gt 100MB) { throw 'The signed APK exceeds the GitHub repository file limit of 100 MiB.' }
$tools = Join-Path 'F:/SDKs/android-sdk' 'build-tools/36.0.0'
$env:JAVA_HOME = 'F:/SDKs/jdk21'

$badging = & (Join-Path $tools 'aapt.exe') dump badging $source
if ($LASTEXITCODE -ne 0) { throw 'Could not read the APK version.' }
$package = $badging | Select-String "^package: name='com.kodofact.talkie' versionCode='([1-9][0-9]*)'"
$nativeCode = ($badging | Select-String '^native-code:').Line
$abis = @('armeabi-v7a', 'arm64-v8a', 'x86_64')
if (!$package -or ($abis | Where-Object { $nativeCode -notlike "*'$_'*" })) {
    throw 'Expected a universal Talkie APK with ARM, ARM64, and x86-64.'
}
$version = [long]$package.Matches[0].Groups[1].Value
$nameMatch = $badging | Select-String "versionName='([^']+)'"
$versionName = if ($nameMatch) { $nameMatch.Matches[0].Groups[1].Value } else { $null }
if (!$PSBoundParameters.ContainsKey('MinimumSupportedBuild')) { $MinimumSupportedBuild = $version }
if ($MinimumSupportedBuild -le 0 -or $MinimumSupportedBuild -gt $version) { throw 'Minimum supported build must be positive and no greater than the APK version.' }
$current = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$sha256 = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
if ($version -lt $current.version -or ($version -eq $current.version -and $sha256 -ne $current.sha256)) {
    throw "Android build $version cannot replace published build $($current.version). Set a higher version code."
}
if ($version -gt $current.version -and $current.versionName -and $versionName) {
    if ($versionName -notmatch '^\d+\.\d+\.\d+$' -or [version]$versionName -le [version]$current.versionName) {
        throw "Version $versionName must be higher than the published $($current.versionName). Build with scripts/build-android.ps1."
    }
}

$signer = Join-Path $tools 'apksigner.bat'
$new = & $signer verify --print-certs $source
if ($LASTEXITCODE -ne 0) { throw 'The APK signature could not be verified.' }
$old = & $signer verify --print-certs $download
if ($LASTEXITCODE -ne 0 -or ($new | Select-String 'certificate SHA-256 digest').Line -ne ($old | Select-String 'certificate SHA-256 digest').Line) {
    throw 'The APK must use the same signing key as the published app.'
}
if ($source -ne (Resolve-Path -LiteralPath $download).Path) {
    Copy-Item -LiteralPath $source -Destination $download
}
if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha256) {
    throw 'The download does not match the signed APK.'
}
$release = [ordered]@{ version = $version; versionName = $versionName; minimumSupportedBuild = $MinimumSupportedBuild; sizeBytes = (Get-Item -LiteralPath $download).Length; sha256 = $sha256; abis = $abis }
if ($NotesEnglish -or $NotesBangla) { $release['notes'] = @{ en = @($NotesEnglish | Where-Object { $_ }); bn = @($NotesBangla | Where-Object { $_ }) } }
$release | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifest -Encoding utf8NoBOM
Write-Output "Talkie.apk and release metadata are ready for build $version."
