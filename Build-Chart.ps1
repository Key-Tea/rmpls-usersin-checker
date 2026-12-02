<#
.SYNOPSIS
    Builds the "people in club" chart page(s) from the readings CSV.

.DESCRIPTION
    Browsers block file:// pages from reading local CSVs, so readings are embedded
    into the HTML (chart-template.html).

    Default mode: writes one page (chart.html next to the script) for -Date (default: today).
    It reloads itself every 60 s; log-usersin.cmd rebuilds it after every reading.

    -All mode: reads the CSV once and writes a static site into -OutDir:
        index.html            today's chart (reloads every 60 s)
        days/YYYY-MM-DD.html  one page per day present in the CSV
        .nojekyll
    Pages link to the previous/next day and back to today.

    Works on Windows PowerShell 5.1 and PowerShell 7+ (Windows and Linux).
    "Today" is local time, so set TZ=Europe/Warsaw on a UTC machine.

.EXAMPLE
    .\Build-Chart.ps1
.EXAMPLE
    .\Build-Chart.ps1 -Date 2026-12-02
.EXAMPLE
    pwsh ./Build-Chart.ps1 -All -CsvPath ./data-branch/users_in.csv -OutDir ./_site
#>
[CmdletBinding()]
param(
    [string]$CsvPath,
    [string]$OutPath,
    [string]$Date = (Get-Date).ToString('yyyy-MM-dd'),
    [switch]$All,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
# PS 5.1 doesn't populate $PSScriptRoot in param defaults, so resolve here.
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $CsvPath) { $CsvPath = Join-Path (Join-Path $root 'data') 'users_in.csv' }
if (-not $OutPath) { $OutPath = Join-Path $root 'chart.html' }
if (-not $OutDir) { $OutDir = Join-Path $root '_site' }

$utf8 = New-Object System.Text.UTF8Encoding($false)

# Returns a hashtable: date (yyyy-MM-dd) -> list of points {s, v, e}, in CSV order.
function Read-Readings([string]$Path) {
    $byDate = @{}
    if (-not (Test-Path -LiteralPath $Path)) { return $byDate }
    foreach ($r in (Import-Csv -LiteralPath $Path -Encoding UTF8)) {
        # timestamp looks like 2026-12-02T19:27:19+01:00 -> local date + time as written
        if ($r.timestamp -notmatch '^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2}):(\d{2})') { continue }
        $d = $Matches[1]
        $sec = [int]$Matches[2] * 3600 + [int]$Matches[3] * 60 + [int]$Matches[4]
        $v = $null
        if ($r.users_in -match '^\d+$') { $v = [int]$r.users_in }
        if (-not $byDate.ContainsKey($d)) { $byDate[$d] = New-Object System.Collections.ArrayList }
        [void]$byDate[$d].Add([pscustomobject]@{ s = $sec; v = $v; e = [string]$r.error })
    }
    return $byDate
}

function Write-FileAtomic([string]$Path, [string]$Text) {
    $dir = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, $Text, $utf8)
    Move-Item -LiteralPath $tmp -Destination $Path -Force   # atomic-ish swap, no half-written page
}

# <a> for a day-navigation link, or '' when there is no target. Hrefs/labels are
# built only from validated yyyy-MM-dd dates and fixed strings.
function Get-Link([string]$Href, [string]$Label) {
    if (-not $Href) { return '' }
    return '<a href="' + $Href + '">' + $Label + '</a>'
}

function Render-Page([string]$Template, [string]$Day, $Points, [string]$Prev, [string]$Next, [string]$TodayLink, [bool]$Live) {
    $json = if ($Points -and $Points.Count) { ConvertTo-Json -InputObject @($Points) -Compress } else { '[]' }
    $json = $json.Replace('</', '<\/')   # keep error texts from closing the <script> tag
    $generated = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $refresh = if ($Live) { '<meta http-equiv="refresh" content="60">' } else { '' }
    $note = if ($Live) { ' &middot; page reloads every minute' } else { '' }   # entity: keep this file ASCII for PS 5.1
    # __DATA__ last: error texts are untrusted and must not be touched by other placeholders.
    $html = $Template.Replace('__REFRESH__', $refresh).Replace('__RELOAD_NOTE__', $note)
    $html = $html.Replace('__PREV__', $Prev).Replace('__NEXT__', $Next).Replace('__TODAY_LINK__', $TodayLink)
    $html = $html.Replace('__DATE__', $Day).Replace('__GENERATED__', $generated)
    return $html.Replace('__DATA__', $json)
}

try {
    $template = Get-Content -LiteralPath (Join-Path $root 'chart-template.html') -Raw -Encoding UTF8
    $byDate = Read-Readings $CsvPath

    if (-not $All) {
        $html = Render-Page $template $Date $byDate[$Date] '' '' '' $true
        Write-FileAtomic $OutPath $html
        exit 0
    }

    $today = (Get-Date).ToString('yyyy-MM-dd')
    $days = @($byDate.Keys | Sort-Object)   # yyyy-MM-dd sorts chronologically as text
    $daysDir = Join-Path $OutDir 'days'
    if (-not (Test-Path -LiteralPath $daysDir)) { New-Item -ItemType Directory -Path $daysDir -Force | Out-Null }
    # Drop pages of days no longer in the CSV (e.g. a reused OutDir).
    Get-ChildItem -LiteralPath $daysDir -Filter '*.html' | Where-Object { $days -notcontains $_.BaseName } | Remove-Item -Force

    for ($i = 0; $i -lt $days.Count; $i++) {
        $d = $days[$i]
        $prev = if ($i -gt 0) { Get-Link "$($days[$i - 1]).html" "&larr; $($days[$i - 1])" } else { '' }
        $next = if ($i -lt $days.Count - 1) { Get-Link "$($days[$i + 1]).html" "$($days[$i + 1]) &rarr;" } else { '' }
        $html = Render-Page $template $d $byDate[$d] $prev $next (Get-Link '../index.html' 'today') $false
        Write-FileAtomic (Join-Path $daysDir "$d.html") $html
    }

    $before = @($days | Where-Object { $_ -lt $today })
    $prev = if ($before.Count) { $p = $before[$before.Count - 1]; Get-Link "days/$p.html" "&larr; $p" } else { '' }
    Write-FileAtomic (Join-Path $OutDir 'index.html') (Render-Page $template $today $byDate[$today] $prev '' '' $true)
    [IO.File]::WriteAllText((Join-Path $OutDir '.nojekyll'), '', $utf8)
}
catch {
    [Console]::Error.WriteLine("ERROR: Build-Chart: $($_.Exception.Message)")
    exit 1
}
exit 0
