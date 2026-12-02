<#
.SYNOPSIS
    Offline test of Build-Chart.ps1 -All against tests/fixtures/users_in.csv.
    Exits 0 when all checks pass, 1 otherwise. Runs on Windows PowerShell 5.1 and pwsh.
#>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent $here
$fixture = Join-Path (Join-Path $here 'fixtures') 'users_in.csv'
$out = Join-Path ([IO.Path]::GetTempPath()) ('buildsite-test-' + [guid]::NewGuid().ToString('N'))

# Expected points per page (fixture has no readings for "today").
$expected = [ordered]@{
    'index.html'            = 0
    'days/2026-11-30.html'  = 4
    'days/2026-12-01.html'  = 2
}
$failures = New-Object System.Collections.ArrayList
# Extracts the embedded DATA array. Assign first, then enumerate: PS 5.1 returns a JSON
# array as one object from ConvertFrom-Json, and turns '[]' into $null.
function Get-PageData([string]$Html) {
    $m = [regex]::Match($Html, '(?m)^const DATA = (.*?);   //')
    if (-not $m.Success) { throw 'DATA not found' }
    $o = ConvertFrom-Json -InputObject $m.Groups[1].Value
    return ,@($o | Where-Object { $null -ne $_ })
}
function Check([bool]$Cond, [string]$Msg) {
    if ($Cond) { Write-Host "ok   $Msg" } else { Write-Host "FAIL $Msg"; [void]$failures.Add($Msg) }
}

try {
    # Run the build in a child process, the way CI does, with the same PowerShell edition.
    $exe = (Get-Process -Id $PID).Path
    & $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Build-Chart.ps1') -All -CsvPath $fixture -OutDir $out
    Check ($LASTEXITCODE -eq 0) "Build-Chart.ps1 -All exits 0 (got $LASTEXITCODE)"
    Check (Test-Path -LiteralPath (Join-Path $out '.nojekyll')) '.nojekyll exists'

    foreach ($rel in $expected.Keys) {
        $path = Join-Path $out $rel
        if (-not (Test-Path -LiteralPath $path)) { Check $false "$rel exists"; continue }
        Check $true "$rel exists"
        $html = [IO.File]::ReadAllText($path)

        try { $data = Get-PageData $html } catch { $data = $null }
        Check ($null -ne $data) "$rel DATA parses as JSON"
        if ($null -ne $data) { Check ($data.Count -eq $expected[$rel]) "$rel has $($expected[$rel]) points (got $($data.Count))" }

        # Only one closing script tag: the real one. Embedded ones must be escaped.
        $closings = [regex]::Matches($html, '</script>', 'IgnoreCase').Count
        Check ($closings -eq 1) "$rel has exactly one </script> (got $closings)"

        $isIndex = $rel -eq 'index.html'
        Check (($html -match 'http-equiv="refresh"') -eq $isIndex) "$rel auto-refresh only on index"
        Check ($html -notmatch '__[A-Z_]+__') "$rel has no leftover placeholders"

        $nav = [regex]::Match($html, '(?s)<nav class="days">(.*?)</nav>').Groups[1].Value
        $dir = Split-Path -Parent $path
        foreach ($h in [regex]::Matches($nav, 'href="([^"]+)"')) {
            $target = Join-Path $dir ($h.Groups[1].Value -replace '/', [IO.Path]::DirectorySeparatorChar)
            Check (Test-Path -LiteralPath $target) "$rel link '$($h.Groups[1].Value)' resolves"
        }
    }

    # Error text with </script> and quotes survives, escaped, on the failed day.
    $day1 = [IO.File]::ReadAllText((Join-Path $out 'days/2026-11-30.html'))
    # (PS 5.1 writes '<' as <, pwsh as '<\/'; either way it parses back to the original.)
    $d1 = Get-PageData $day1
    $failed = @($d1 | Where-Object { $null -eq $_.v })
    Check ($failed.Count -eq 1) 'day 2026-11-30 has one failed reading'
    $want = 'Club page returned HTTP 503. </script><script>alert("x")</script> ''q'''
    Check ($failed.Count -eq 1 -and $failed[0].e -eq $want) 'error text round-trips intact'

    # Navigation shape.
    $day2 = [IO.File]::ReadAllText((Join-Path $out 'days/2026-12-01.html'))
    Check ($day1 -match 'href="2026-12-01.html"' -and $day1 -notmatch '&larr;') 'first day: next link only'
    Check ($day2 -match 'href="2026-11-30.html"' -and $day2 -notmatch '&rarr;') 'last day: prev link only'
    Check ($day1 -match 'href="../index.html"') 'day page links back to today'
    $index = [IO.File]::ReadAllText((Join-Path $out 'index.html'))
    Check ($index -match 'href="days/2026-12-01.html"') 'index links to previous day'
}
catch {
    Check $false "unexpected error: $($_.Exception.Message)"
}
finally {
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
}

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed."; exit 1 }
Write-Host 'All checks passed.'
exit 0
