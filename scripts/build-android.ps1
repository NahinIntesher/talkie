param(
    # Use -Minor for a bigger release (0.1.4 -> 0.2.0). Every release raises at least the patch number.
    [switch]$Minor,
    # Show the next version without changing or building anything.
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$mobile = Join-Path $root 'apps/mobile'
$pubspec = Join-Path $mobile 'pubspec.yaml'
$manifest = Get-Content -LiteralPath (Join-Path $root 'apps/web/public/android-release.json') -Raw | ConvertFrom-Json

$text = Get-Content -LiteralPath $pubspec -Raw
$match = [regex]::Match($text, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
if (!$match.Success) { throw 'pubspec.yaml needs a version such as 0.1.0+4050.' }
$major = [int]$match.Groups[1].Value
$minorPart = [int]$match.Groups[2].Value
$patch = [int]$match.Groups[3].Value
$build = [long]$match.Groups[4].Value

# Always move past both the source tree and the published release, so a build number is never reused.
$build = [Math]::Max($build, [long]$manifest.version) + 1
if ($manifest.versionName -match '^(\d+)\.(\d+)\.(\d+)$') {
    $published = [version]$manifest.versionName
    if ([version]"$major.$minorPart.$patch" -lt $published) { $major = $published.Major; $minorPart = $published.Minor; $patch = $published.Build }
}
if ($Minor -or $patch -ge 20) { $minorPart += 1; $patch = 0 } else { $patch += 1 }
$name = "$major.$minorPart.$patch"

if ($DryRun) { Write-Output "Next release: $name (build $build)"; return }

$updated = $text.Remove($match.Index, $match.Length).Insert($match.Index, "version: $name+$build")
Set-Content -LiteralPath $pubspec -Value $updated -NoNewline -Encoding utf8NoBOM
Write-Output "Building Talkie $name (build $build)"

Push-Location $mobile
try {
    & (Join-Path $PSScriptRoot 'flutter.ps1') build apk --release '--target-platform=android-arm,android-arm64,android-x64' `
        --build-name=$name --build-number=$build
    if ($LASTEXITCODE -ne 0) { throw 'The Android build failed.' }
} catch {
    Set-Content -LiteralPath $pubspec -Value $text -NoNewline -Encoding utf8NoBOM
    throw
} finally { Pop-Location }

$output = Join-Path $mobile 'build/app/outputs/flutter-apk'
Copy-Item -LiteralPath (Join-Path $output 'app-release.apk') -Destination (Join-Path $output 'Talkie.apk') -Force
Write-Output "Ready: $(Join-Path $output 'Talkie.apk')"
