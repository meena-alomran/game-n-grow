# Runs the auth tests in ISOLATED temporary Godot projects, so the real autoloads
# (RunLog uploads, GameSettings fetch) and the real Supabase are never touched, and the
# tests write their files under their own user:// folder, not the game's.
#
#   Project A: the real AuthService + AuthValidators with a FAKE gateway (no network).
#   Project B: the REAL SupabaseClient against a tiny local mock server (127.0.0.1:8765,
#              needs Python on PATH; port 8765 must be free).
#   Project C: a trimmed copy of the whole game (no 3D models) with the REAL caregiver
#              screens, a fake gateway and Supabase switched off: smoke-tests sign-up,
#              the sign-in gate on the dashboard/settings/run detail, sign-out and idle.
#
# Usage (PowerShell, from anywhere):
#   .\run_auth_tests.ps1 -GodotExe "C:\path\to\Godot_..._console.exe"
# or set the GODOT_EXE environment variable once. Use the *_console.exe build so the
# results are printed in the terminal.
#
# Exit code: 0 = every test passed.
param(
    [string]$GodotExe = $env:GODOT_EXE
)

$ErrorActionPreference = "Stop"
if (-not $GodotExe -or -not (Test-Path $GodotExe)) {
    Write-Error "Pass -GodotExe <path to the Godot console executable> or set GODOT_EXE."
    exit 2
}

$testsDir = $PSScriptRoot
$projectDir = Split-Path $testsDir -Parent
$stamp = [guid]::NewGuid().ToString("N")
$tmpA = Join-Path $env:TEMP "spectropica_auth_tests_A_$stamp"
$tmpB = Join-Path $env:TEMP "spectropica_auth_tests_B_$stamp"
$tmpC = Join-Path $env:TEMP "spectropica_auth_tests_C_$stamp"
$failed = $false
$server = $null

function New-TestProject([string]$dir, [string]$autoloads) {
    New-Item -ItemType Directory -Path (Join-Path $dir "Auth"), (Join-Path $dir "tests\fakes") -Force | Out-Null
    foreach ($file in "auth_validators.gd", "auth_service.gd", "supabase_client.gd") {
        Copy-Item (Join-Path $projectDir "Auth\$file") (Join-Path $dir "Auth")
    }
    Copy-Item (Join-Path $testsDir "fakes\*.gd") (Join-Path $dir "tests\fakes")
    $config = "config_version=5`n`n[application]`n`nconfig/name=`"spectropica_auth_tests`"`n`n[autoload]`n`n$autoloads`n"
    Set-Content -Path (Join-Path $dir "project.godot") -Value $config -Encoding utf8
}

# Prints Godot's output as it comes and returns ONLY the exit code. Godot writes some
# messages to stderr; those must not abort the script, so errors are not made fatal here.
function Invoke-Godot([string]$dir, [string[]]$extra) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $GodotExe --headless --path $dir @extra 2>&1 | ForEach-Object { Write-Host "$_" }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $previous
    return [int]$code
}

try {
    # ---------------- Project A: AuthService with a fake gateway
    New-TestProject $tmpA ("GameSettings=`"*res://tests/fakes/game_settings_stub.gd`"`n" +
        "SupabaseClient=`"*res://tests/fakes/fake_supabase_client.gd`"`n" +
        "AuthService=`"*res://Auth/auth_service.gd`"")
    # The care team data layer (CareTeam\*.gd) needs the AuthService autoload, so it goes into
    # project A only (project B has no AuthService).
    New-Item -ItemType Directory -Path (Join-Path $tmpA "CareTeam") -Force | Out-Null
    Copy-Item (Join-Path $projectDir "CareTeam\*.gd") (Join-Path $tmpA "CareTeam")
    Copy-Item (Join-Path $testsDir "*_test.gd") (Join-Path $tmpA "tests")
    Write-Host "== importing project A (twice: the first pass registers the class_name scripts)"
    Invoke-Godot $tmpA @("--import") | Out-Null
    Invoke-Godot $tmpA @("--import") | Out-Null
    foreach ($test in Get-ChildItem (Join-Path $tmpA "tests") -Filter "*_test.gd") {
        Write-Host "== $($test.Name)"
        $code = Invoke-Godot $tmpA @("-s", "res://tests/$($test.Name)"); if ($code -ne 0) { Write-Host "!! $($test.Name) exited with code $code"; $failed = $true }
    }

    # ---------------- Project B: the real SupabaseClient against the mock server
    New-TestProject $tmpB ("GameSettings=`"*res://tests/fakes/game_settings_stub.gd`"`n" +
        "SupabaseClient=`"*res://Auth/supabase_client.gd`"")
    Copy-Item (Join-Path $testsDir "gateway\*_test.gd") (Join-Path $tmpB "tests")
    Write-Host "== importing project B"
    Invoke-Godot $tmpB @("--import") | Out-Null

    $server = Start-Process python -ArgumentList "`"$(Join-Path $testsDir 'fakes\mock_supabase_server.py')`"" `
        -PassThru -WindowStyle Hidden
    $up = $false
    for ($i = 0; $i -lt 25 -and -not $up; $i++) {
        Start-Sleep -Milliseconds 200
        try { Invoke-WebRequest -Uri "http://127.0.0.1:8765/auth/v1/ok" -UseBasicParsing | Out-Null; $up = $true } catch { }
    }
    if (-not $up) { Write-Host "Mock server did not start (is port 8765 in use, is Python on PATH?)"; $failed = $true }
    else {
        foreach ($test in Get-ChildItem (Join-Path $tmpB "tests") -Filter "*_test.gd") {
            Write-Host "== $($test.Name)"
            $code = Invoke-Godot $tmpB @("-s", "res://tests/$($test.Name)"); if ($code -ne 0) { Write-Host "!! $($test.Name) exited with code $code"; $failed = $true }
        }
    }

    # ---------------- Project C: real caregiver screens with a fake gateway
    Write-Host "== preparing project C (trimmed copy of the game)"
    robocopy $projectDir $tmpC /E /XD ".godot" "models" "PlayerCharacter" "Map" "tests" "StoreImages" "godot-prototype-texture" "Images" /XF "*.blend" "*.blend1" "dev_login.cfg" /NFL /NDL /NJH /NJS /NP | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tmpC "tests\fakes") -Force | Out-Null
    Copy-Item (Join-Path $testsDir "fakes\*.gd") (Join-Path $tmpC "tests\fakes")
    Copy-Item (Join-Path $testsDir "screens\*_test.gd") (Join-Path $tmpC "tests")
    # Switch Supabase off in this copy so RunLog/GameSettings never try the network.
    $gsPath = Join-Path $tmpC "GameSettings.gd"
    $gs = Get-Content $gsPath -Raw
    $gs = $gs -replace 'const SUPABASE_URL := "[^"]*"', 'const SUPABASE_URL := "https://YOUR-PROJECT.supabase.co"'
    $gs = $gs -replace 'const SUPABASE_ANON_KEY := "[^"]*"', 'const SUPABASE_ANON_KEY := "YOUR-KEY"'
    Set-Content -Path $gsPath -Value $gs -Encoding utf8
    $config = "config_version=5`n`n[application]`n`nconfig/name=`"spectropica_screen_smoke`"`n`n[autoload]`n`n" +
        "Wallet=`"*res://Wallet.gd`"`nGameSettings=`"*res://GameSettings.gd`"`nRunLog=`"*res://RunLog.gd`"`n" +
        "SupabaseClient=`"*res://tests/fakes/fake_supabase_client.gd`"`nAuthService=`"*res://Auth/auth_service.gd`"`n"
    Set-Content -Path (Join-Path $tmpC "project.godot") -Value $config -Encoding utf8
    Write-Host "== importing project C (twice: the first pass registers classes, the second imports assets)"
    Invoke-Godot $tmpC @("--import") | Out-Null
    Invoke-Godot $tmpC @("--import") | Out-Null
    foreach ($test in Get-ChildItem (Join-Path $tmpC "tests") -Filter "*_test.gd") {
        Write-Host "== $($test.Name)"
        $code = Invoke-Godot $tmpC @("-s", "res://tests/$($test.Name)"); if ($code -ne 0) { Write-Host "!! $($test.Name) exited with code $code"; $failed = $true }
    }
}
finally {
    if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item -Recurse -Force $tmpA, $tmpB, $tmpC -ErrorAction SilentlyContinue
}

if ($failed) { Write-Host "SOME TESTS FAILED"; exit 1 }
Write-Host "ALL TESTS PASSED"
exit 0
