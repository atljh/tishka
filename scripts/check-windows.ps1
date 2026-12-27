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
  $all = if ($name -like "large*") { [System.Drawing.Rectangle]::new(0, 0, 1920, 1080) } else { [System.Windows.Forms.Screen]::PrimaryScreen.Bounds }
  $image = [System.Drawing.Bitmap]::new($all.Width, $all.Height)
  $pen = [System.Drawing.Graphics]::FromImage($image)
  $pen.CopyFromScreen($all.Location, [System.Drawing.Point]::Empty, $all.Size)
  $image.Save("$PWD\dist\shots\$name.png")
  $pen.Dispose(); $image.Dispose()
}
# What Claude Code does with a hook that has `args`: starts the program itself, the payload on its standard input.
function Hook($event, $more = @{}, $session = "check") {
  $settings = Get-Content "$env:CLAUDE_CONFIG_DIR\settings.json" -Raw | ConvertFrom-Json
  $hook = $settings.hooks.$event[0].hooks[0]
  $start = [System.Diagnostics.ProcessStartInfo]::new($hook.command)
  foreach ($argument in $hook.args) { $start.ArgumentList.Add($argument) }
  $start.RedirectStandardInput = $start.RedirectStandardOutput = $start.RedirectStandardError = $true
  $start.CreateNoWindow = $true
  $clock = [System.Diagnostics.Stopwatch]::StartNew()
  $process = [System.Diagnostics.Process]::Start($start)
  $payload = @{ hook_event_name = $event; session_id = $session; cwd = "C:\work\api" } + $more | ConvertTo-Json -Compress
  $process.StandardInput.Write($payload); $process.StandardInput.Close()
  $said = $process.StandardOutput.ReadToEnd() + $process.StandardError.ReadToEnd()
  $process.WaitForExit()
  Must "the hook for $event is silent and succeeds ($($clock.ElapsedMilliseconds) ms)" ($process.ExitCode -eq 0 -and $said -eq "")
}
function Knows($text) { (Test-Path "$env:TISHKA_HOME\state.json") -and (Get-Content "$env:TISHKA_HOME\state.json" -Raw) -match $text }

& $tishka version
$running = Start-Process $app -PassThru
Soon "he listens" { Listening }
Start-Sleep 1; Shot "hello"; Start-Sleep 5
$brought = $running.Modules | Where-Object { $_.ModuleName -match "^(swift|_?Foundation|dispatch|BlocksRuntime|vcruntime|msvcp\d|concrt)" }   # msvcp_win is Windows' own
$strange = $brought | Where-Object { $_.FileName -notlike "$PWD\dist\*" } | ForEach-Object FileName
Must "he brings what he needs along: $(@($brought).Count) libraries, from elsewhere: $strange" ($brought -and -not $strange)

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

"--- the mouse"
Add-Type -Namespace Win -Name Api -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint what, int x, int y, uint data, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint what, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern System.IntPtr SetThreadDpiAwarenessContext(System.IntPtr context);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(System.IntPtr window, System.Text.StringBuilder text, int room);
[DllImport("user32.dll")] public static extern bool SystemParametersInfoW(uint what, int value, System.IntPtr more, uint how);
"@
$middle = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / 2
function Point($x, $y) { [Win.Api]::SetCursorPos($x - 3, $y) | Out-Null; [Win.Api]::mouse_event(1, 3, 0, 0, [UIntPtr]::Zero) }
function Click($down) { [Win.Api]::mouse_event($down, 0, 0, 0, [UIntPtr]::Zero); [Win.Api]::mouse_event($down * 2, 0, 0, 0, [UIntPtr]::Zero) }
function Front { $text = [System.Text.StringBuilder]::new(300); [Win.Api]::GetWindowTextW([Win.Api]::GetForegroundWindow(), $text, 300) | Out-Null; $text.ToString() }

Point $middle 10; Start-Sleep 2; Shot "tiles"
Click 8; Start-Sleep 1; Shot "menu"
[Win.Api]::keybd_event(27, 0, 0, [UIntPtr]::Zero); [Win.Api]::keybd_event(27, 0, 2, [UIntPtr]::Zero)   # Esc
Point $middle 600; Start-Sleep 1

# A session in a window of its own, whose hooks have a hidden console, as Claude Code's do. Then another window in front of it.
$work = "`$Host.UI.RawUI.WindowTitle = 'the session is here'; function Must(`$what, `$ok) {}; function Hook {${function:Hook}}; Hook 'PermissionRequest' @{ tool_name = 'Bash'; tool_input = @{ command = 'npm test' } } 'windowed'"
Start-Process (Get-Process -Id $PID).Path -ArgumentList "-NoProfile", "-NoExit", "-EncodedCommand", ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($work)))
Soon "its question has arrived" { Knows '"windowed"' }
Start-Process notepad.exe; Start-Sleep 3
Must "another window is in front" ((Front) -notmatch "the session is here")
Point $middle 45; Start-Sleep 1; Shot "before"
Click 2; Start-Sleep 1; Shot "opened"
Must "a click on the card brings the session's window forward, now: $(Front)" ((Front) -match "the session is here")
Point $middle 600

$second = Start-Process $app -PassThru
Must "a second copy leaves" ($second.WaitForExit(10000) -and -not $running.HasExited)

# At rest he costs nothing.
Start-Sleep 5
$before = $running.TotalProcessorTime.TotalMilliseconds; Start-Sleep 10; $running.Refresh()
"ten seconds at rest: {0:N0} ms of work, {1:N0} MB" -f ($running.TotalProcessorTime.TotalMilliseconds - $before), ($running.WorkingSet64 / 1MB)

# Another display: a larger one, at 150 %.
try { Set-DisplayResolution -Width 1920 -Height 1080 -Force } catch { "no other resolution: $_" }
[Win.Api]::SystemParametersInfoW(0x9F, 2, [IntPtr]::Zero, 1) | Out-Null   # what the slider in Settings does
[Win.Api]::SetThreadDpiAwarenessContext([IntPtr](-4)) | Out-Null   # for the pictures: every pixel
function Scaled { (Get-Content "$env:TISHKA_HOME\*.log" | Select-String "display: " | Select-Object -Last 1) -match "at 150 %" }
Soon "he grows with the display" { Scaled }
Hook "PermissionRequest" @{ tool_name = "Bash"; tool_input = @{ command = "npm test" } }
Start-Sleep 1; Shot "large"
Stop-Process $running -Force; $running.WaitForExit()
$running = Start-Process $app -PassThru
Soon "he starts there too" { Listening }
Point 960 10; Start-Sleep 2; Shot "large-tiles"
Must "at its scale" (Scaled)

& $tishka uninstall
Must "uninstall" ($LASTEXITCODE -eq 0 -and (Get-Content "$env:CLAUDE_CONFIG_DIR\settings.json" -Raw) -notmatch "#tishka")
Stop-Process $running -Force
