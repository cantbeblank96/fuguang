param([string]$Destination)
# Standalone x64 build for machines with MSVC and the Windows SDK only.
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot)
$root=(Get-Location).Path
$sdk=(Get-Item (Get-Command flutter.bat).Source).Directory.Parent.FullName
$engine="$sdk\bin\cache\artifacts\engine"
$wrapper="$engine\windows-x64\cpp_client_wrapper"
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -all -products '*' -property installationPath | Where-Object {Test-Path "$_\VC\Tools\MSVC"} | Select-Object -First 1
$vc=(Get-ChildItem "$vs\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
$kits="${env:ProgramFiles(x86)}\Windows Kits\10"
$ver=(Get-ChildItem "$kits\Include" -Directory | Sort-Object Name -Descending | Select-Object -First 1).Name
$env:INCLUDE="$vc\include;$kits\Include\$ver\ucrt;$kits\Include\$ver\shared;$kits\Include\$ver\um;$kits\Include\$ver\winrt"
$env:LIB="$vc\lib\x64;$kits\Lib\$ver\ucrt\x64;$kits\Lib\$ver\um\x64"
$env:Path="$vc\bin\Hostx64\x64;$kits\bin\$ver\x64;$env:Path"
$plugin=((Get-Content .flutter-plugins-dependencies -Raw | ConvertFrom-Json).plugins.windows | Where-Object name -eq file_selector_windows).path
$out=if($Destination){$Destination}else{"$root\build\windows\x64\runner\Release"}
New-Item "$out\data","$root\build\obj" -ItemType Directory -Force | Out-Null
Copy-Item "$engine\windows-x64-release\flutter_windows.dll" $out
Copy-Item "$engine\windows-x64\icudtl.dat" "$out\data"
Copy-Item "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC145.CRT\*.dll" $out -Force
Set-Location "$root\windows\runner"
rc.exe /nologo /fo "$root\build\obj\Runner.res" Runner.rc
if($LASTEXITCODE){throw 'Resource compilation failed'}
Set-Location "$root\build\obj"
# Compile the wrappers and the single registered desktop plugin into the runner.
cl.exe /nologo /MD /EHsc /std:c++17 /O2 /utf-8 /DNOMINMAX /DUNICODE /D_UNICODE /DFLUTTER_PLUGIN_IMPL /DNDEBUG /I"$engine\windows-x64-release" /I"$wrapper\include" /I"$plugin\windows\include" /I"$root\windows" "$root\windows\runner\*.cpp" "$root\windows\flutter\generated_plugin_registrant.cc" "$plugin\windows\*.cpp" "$wrapper\core_implementations.cc" "$wrapper\standard_codec.cc" "$wrapper\plugin_registrar.cc" "$wrapper\flutter_engine.cc" "$wrapper\flutter_view_controller.cc" Runner.res "$engine\windows-x64-release\flutter_windows.dll.lib" /link /IMPLIB:"$root\build\obj\fuguang.lib" /OUT:"$out\fuguang.exe" /SUBSYSTEM:WINDOWS /MANIFEST:EMBED /MANIFESTINPUT:"$root\windows\runner\runner.exe.manifest" user32.lib gdi32.lib shell32.lib ole32.lib oleaut32.lib uuid.lib advapi32.lib dwmapi.lib comdlg32.lib shlwapi.lib
if($LASTEXITCODE){throw 'Runner compilation failed'}
Set-Location $root
