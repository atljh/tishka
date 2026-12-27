# Runs dist\Tishka the way a user's computer would, without Swift on the path and in folders of its own: starts him, connects him,
# plays Claude Code by running exactly what the settings say, and looks whether it arrived. Pictures of the screen go to dist\shots.
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot\.."
$tishka = "$PWD\dist\Tishka\tishka.exe"; $app = "$PWD\dist\Tishka\TishkaApp.exe"
$place = Join-Path $env:RUNNER_TEMP "t"
if (Test-Path $place) { Remove-Item -Recurse -Force $place }
New-Item -ItemType Directory -Force "$place\claude", "dist\shots" | Out-Null
$env:TISHKA_HOME = "$place\home"
$env:CLAUDE_CONFIG_DIR = "$place\claude"
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
$env:TERM_PROGRAM = $null

function Must($what, $ok) { if (-not $ok) { Get-Content "$env:TISHKA_HOME\*.log" -ErrorAction Ignore; throw "failed: $what" }; "ok: $what" }
function Soon($what, [scriptblock]$is) {
  $end = (Get-Date).AddSeconds(15)
  while (-not (& $is) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
  Must $what (& $is)
}
function Listening { (& $tishka status | Out-String) -notmatch "not running" }
function Shot($name) {
  Add-Type -AssemblyName System.Drawing, System.Windows.Forms
  $all = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $image = [System.Drawing.Bitmap]::new($all.Width, $all.Height)
  $pen = [System.Drawing.Graphics]::FromImage($image)
  $pen.CopyFromScreen($all.Location, [System.Drawing.Point]::Empty, $all.Size)
  $image.Save("$PWD\dist\shots\$name.png")
  $pen.Dispose(); $image.Dispose()
}
# What Claude Code does with a hook that has `args`: starts the program itself, the payload on its standard input.
function Hook($event, $more = @{}) {
  $settings = Get-Content "$env:CLAUDE_CONFIG_DIR\settings.json" -Raw | ConvertFrom-Json
  $hook = $settings.hooks.$event[0].hooks[0]
  $start = [System.Diagnostics.ProcessStartInfo]::new($hook.command)
  foreach ($argument in $hook.args) { $start.ArgumentList.Add($argument) }
  $start.RedirectStandardInput = $start.RedirectStandardOutput = $start.RedirectStandardError = $true
  $start.CreateNoWindow = $true
  $clock = [System.Diagnostics.Stopwatch]::StartNew()
  $process = [System.Diagnostics.Process]::Start($start)
  $payload = @{ hook_event_name = $event; session_id = "check"; cwd = "C:\work\api" } + $more | ConvertTo-Json -Compress
  $process.StandardInput.Write($payload); $process.StandardInput.Close()
  $said = $process.StandardOutput.ReadToEnd() + $process.StandardError.ReadToEnd()
  $process.WaitForExit()
  Must "the hook for $event is silent and succeeds ($($clock.ElapsedMilliseconds) ms)" ($process.ExitCode -eq 0 -and $said -eq "")
}
function Knows($text) { (Test-Path "$env:TISHKA_HOME\state.json") -and (Get-Content "$env:TISHKA_HOME\state.json" -Raw) -match $text }

& $tishka version
$running = Start-Process $app -PassThru
Soon "he listens" { Listening }
Start-Sleep 1; Shot "hello"

& $tishka install
Must "install" ($LASTEXITCODE -eq 0)
Get-Content "$env:CLAUDE_CONFIG_DIR\settings.json" -TotalCount 20
Hook "UserPromptSubmit" @{ prompt = "make the header sticky" }
Soon "the session has arrived" { Knows '"check"' }
Start-Sleep 1; Shot "working"
Hook "PermissionRequest" @{ tool_name = "Bash"; tool_input = @{ command = "npm test" } }
Start-Sleep 1; Shot "question"

"--- killed, and started again"
Stop-Process $running -Force; $running.WaitForExit()
Must "nobody listens" (-not (Listening))
Hook "PreToolUse" @{ tool_name = "Read" }
$running = Start-Process $app -PassThru
Soon "he listens again" { Listening }
Hook "Stop"
Start-Sleep 1; Shot "done"

$second = Start-Process $app -PassThru
Must "a second copy leaves" ($second.WaitForExit(10000) -and -not $running.HasExited)
& $tishka uninstall
Must "uninstall" ($LASTEXITCODE -eq 0 -and (Get-Content "$env:CLAUDE_CONFIG_DIR\settings.json" -Raw) -notmatch "#tishka")

# At rest he costs nothing.
Start-Sleep 5
$before = $running.TotalProcessorTime.TotalMilliseconds; Start-Sleep 10; $running.Refresh()
"ten seconds at rest: {0:N0} ms of work, {1:N0} MB" -f ($running.TotalProcessorTime.TotalMilliseconds - $before), ($running.WorkingSet64 / 1MB)
Stop-Process $running -Force
