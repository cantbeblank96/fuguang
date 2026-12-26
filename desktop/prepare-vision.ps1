param([string]$Destination)
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot)
$dir="$PWD\build\vision"
New-Item -ItemType Directory -Force $dir | Out-Null
function Get-VisionDependency($url,$path,$hash){
  if(!(Test-Path $path)){curl.exe -fLsS --retry 2 $url -o $path}
  if((Get-FileHash $path).Hash -ne $hash){throw "Unexpected file hash for $path"}
}
if(!(Test-Path "$dir\python.exe")){
  Get-VisionDependency 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip' build\python-embed.zip '4ACBED6DD1C744B0376E3B1CF57CE906F9DC9E95E68824584C8099A63025A3C3'
  Expand-Archive build\python-embed.zip $dir -Force
  Add-Content "$dir\python312._pth" 'packages' -Encoding ascii
}
$base='https://storage.googleapis.com/mediapipe-models'
Get-VisionDependency "$base/face_landmarker/face_landmarker/float16/1/face_landmarker.task" "$dir\face.task" '64184E229B263107BC2B804C6625DB1341FF2BB731874B0BCC2FE6544E0BC9FF'
Get-VisionDependency "$base/image_segmenter/selfie_segmenter/float16/1/selfie_segmenter.tflite" "$dir\selfie.tflite" '191AC9529AE506EE0BEEFA6B2C945A172DAB9D07D1E802A290A4E4038226658B'
if(!(Test-Path "$dir\packages\mediapipe\__init__.py")){
  python -m pip install --disable-pip-version-check --no-compile --target "$dir\packages" --python-version 3.12 --only-binary=:all: --no-deps -r desktop\requirements.txt
  if($LASTEXITCODE){throw 'Windows vision dependencies failed to install'}
}
Copy-Item desktop\vision.py $dir -Force
$dest=if($Destination){$Destination+"\vision"}else{"$PWD\build\windows\x64\runner\Release\vision"}
python desktop/pack_vision.py $dir $dest
if($LASTEXITCODE){throw 'Staging Windows vision runtime failed'}
