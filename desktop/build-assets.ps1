param([string]$Destination)
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot)
$root=(Get-Location).Path
$dest=if($Destination){$Destination}else{"$root\build\windows\x64\runner\Release"}
$stage="$root\build\windows-src"
New-Item -ItemType Directory -Force "$stage\.dart_tool","$stage\windows\flutter\ephemeral" | Out-Null
Copy-Item pubspec.yaml,pubspec.lock,.flutter-plugins-dependencies -Destination $stage -Force
Copy-Item lib,shaders,assets,test -Destination $stage -Recurse -Force
Copy-Item windows\CMakeLists.txt "$stage\windows\CMakeLists.txt" -Force
# The only native build hook is for Apple platforms. Exclude it from the
# Windows-only build tree so the build doesn't depend on VS installer metadata.
$data=Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$ort=$data.packages | Where-Object name -eq onnxruntime_v2
$ortRoot=([uri]$ort.rootUri).LocalPath
Copy-Item "$ortRoot\windows\onnxruntime.dll" "$dest\onnxruntime.dll" -Force
$objc=$data.packages | Where-Object name -eq objective_c
if ($objc) {
  # Keep Dart bindings used by the generated plugin registrant, without the Apple-only build hook.
  $dir=([uri]$objc.rootUri).LocalPath
  New-Item -ItemType Directory -Force "$stage\objective_c" | Out-Null
  Copy-Item "$dir\lib","$dir\pubspec.yaml" "$stage\objective_c" -Recurse -Force
  $objc.rootUri='../objective_c/'
}
[IO.File]::WriteAllText("$stage\.dart_tool\package_config.json",($data | ConvertTo-Json -Depth 20))
Copy-Item .dart_tool\package_graph.json "$stage\.dart_tool" -Force
Set-Location $stage
$env:FLUTTER_ROOT=(Get-Item (Get-Command flutter.bat).Source).Directory.Parent.FullName
& "$env:FLUTTER_ROOT\bin\cache\dart-sdk\bin\dartvm.exe" "$env:FLUTTER_ROOT\bin\cache\flutter_tools.snapshot" assemble --no-version-check --output=build-portable -dTargetPlatform=windows-x64 -dTrackWidgetCreation=false -dBuildMode=release '-dTargetFile=lib/main.dart' -dTreeShakeIcons=false -dDartObfuscation=false release_bundle_windows-x64_assets
if($LASTEXITCODE){throw 'Flutter compilation failed'}
Copy-Item build-portable\windows\app.so "$dest\data\app.so" -Force
Copy-Item build-portable\flutter_assets "$dest\data" -Recurse -Force
Set-Location $root
