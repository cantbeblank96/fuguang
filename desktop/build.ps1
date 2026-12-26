param([switch]$SkipPubGet, [switch]$PackageOnly)
$ErrorActionPreference='Stop'
Push-Location (Split-Path $PSScriptRoot)
try {
    $release="$PWD\build\windows\x64\runner\Release"
    if (!$PackageOnly) {
        if (!$SkipPubGet) {
            flutter pub get
            if ($LASTEXITCODE) { throw 'Flutter dependencies unavailable' }
        }
        # Never merge a new runtime into a pre-optimization bundle.
        if ((Test-Path "$release\vision\packages\matplotlib") -or
            (Test-Path "$release\data\flutter_assets\assets\models\*.onnx")) {
            Rename-Item -LiteralPath $release -NewName "Release-backup-$(Get-Date -Format yyyyMMdd-HHmmss)"
        }
        & "$PSScriptRoot\build-runner.ps1" -Destination $release
        & "$PSScriptRoot\build-assets.ps1" -Destination $release
        & "$PSScriptRoot\prepare-vision.ps1" -Destination $release
    }
    foreach ($file in @('fuguang.exe','onnxruntime.dll','data\app.so',
        'data\flutter_assets\shaders\parallax.frag','data\flutter_assets\assets\models\MI-GAN-LICENSE',
        'data\flutter_assets\assets\samples\mona_lisa.webp',
        'vision\python.exe','vision\face.task','vision\selfie.tflite')) {
        if (!(Get-Item -LiteralPath "$release\$file").Length) { throw "Empty file: $file" }
    }
    if ((Get-ChildItem -LiteralPath $release -Recurse -Filter '*.onnx') -or
        (Test-Path "$release\vision\packages\matplotlib")) { throw 'Stale files in Release directory' }
    $packages=New-Item -ItemType Directory -Force "$PWD\build\packages"
    $archive=Join-Path $packages.FullName 'fuguang-windows-x64.zip'
    $temp="$archive.$PID.tmp"
    [IO.Compression.ZipFile]::CreateFromDirectory($release,$temp,[IO.Compression.CompressionLevel]::Optimal,$false)
    [IO.File]::Move($temp,$archive,$true)
    Write-Output "$release\fuguang.exe",$archive
} finally {
    Pop-Location
}
