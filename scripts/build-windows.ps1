# Builds dist\Tishka: the two programs, and the parts of Swift they need, for a computer that has no Swift.
# Then dist\Tishka-<version>-windows.zip of it.
#
#   pwsh scripts\build-windows.ps1
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
Set-Location "$PSScriptRoot\.."

swift build -c release
$built = swift build -c release --show-bin-path
$out = "dist\Tishka"
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item "$built\tishka.exe", "$built\TishkaApp.exe" $out

# What a program names in its import table, and what those name in theirs: all that lies among Swift's own files.
$runtime = $env:Path -split ";" | Where-Object { $_ -and (Test-Path "$_\swiftCore.dll") } | Select-Object -First 1
if (-not $runtime) { throw "Swift's runtime is not on the path" }
$todo = [System.Collections.Generic.Queue[string]]::new()
Get-ChildItem $out -Filter *.exe | ForEach-Object { $todo.Enqueue($_.FullName) }
while ($todo.Count) {
  $imports = llvm-readobj --coff-imports $todo.Dequeue() | Select-String "^\s+Name: (.+\.dll)$" | ForEach-Object { $_.Matches[0].Groups[1].Value }
  foreach ($name in $imports | Sort-Object -Unique) {
    if ((Test-Path "$runtime\$name") -and -not (Test-Path "$out\$name")) {
      Copy-Item "$runtime\$name" $out
      $todo.Enqueue("$out\$name")
    }
  }
}
# Microsoft's C++ runtime, which not every Windows has.
Get-ChildItem "$env:SystemRoot\System32" | Where-Object { $_.Name -in "vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll" } | Copy-Item -Destination $out

$version = (& "$out\tishka.exe" version).Split(" ")[-1]
$zip = "dist\Tishka-$version-windows.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive $out $zip
"Built $zip, {0:N0} MB" -f ((Get-Item $zip).Length / 1MB)
