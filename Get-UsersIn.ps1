<#
.SYNOPSIS
    Prints the current number of people in the Rem Plus Poznan club (span#usersIn),
    optionally appending it to a CSV for trend tracking.

.DESCRIPTION
    1. Logs in via the plain HTML login form (no browser needed).
    2. Fetches /na-terenie-klubu and reads <span id="usersIn">N</span>.
    3. Prints N to stdout (and appends "timestamp,users_in,error" to -CsvPath if given).
    4. Logs out (always, if login succeeded).

    Credentials are taken from (first match wins):
      - -Login / -Password parameters
      - REMPLUS_LOGIN / REMPLUS_PASSWORD environment variables
      - credentials.json next to this script: { "Login": "...", "Password": "..." }

    Transient failures (network errors, HTTP 5xx) are retried once after -RetryDelaySeconds.
    Login failures and page-layout problems are not retried.

    Exit codes: 0 = success, 1 = error (message printed to stderr, and to the CSV if used).
    Works on Windows PowerShell 5.1 and PowerShell 7+.

.EXAMPLE
    .\Get-UsersIn.ps1
.EXAMPLE
    .\Get-UsersIn.ps1 -CsvPath .\data\users_in.csv -MaxJitterSeconds 30
#>
[CmdletBinding()]
param(
    [string]$Login,
    [string]$Password,
    [string]$BaseUrl = 'https://remplus-poznan1.cms.efitness.com.pl',
    [string]$CsvPath,
    [ValidateRange(0, 300)][int]$MaxJitterSeconds = 0,
    [ValidateRange(0, 300)][int]$RetryDelaySeconds = 30
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$UserAgent = 'remplus-users-in-checker/1.0 (every 10 min) | https://github.com/Key-Tea/rmpls-usersin-checker'

function Write-Err([string]$Message) { [Console]::Error.WriteLine("ERROR: $Message") }
function Write-Warn([string]$Message) { [Console]::Error.WriteLine("WARNING: $Message") }

# Error that is worth one retry (network problem, server 5xx).
class TransientError : System.Exception {
    TransientError([string]$msg) : base($msg) {}
}

function Resolve-Credentials {
    $l = $Login; $p = $Password
    if (-not $l) { $l = $env:REMPLUS_LOGIN }
    if (-not $p) { $p = $env:REMPLUS_PASSWORD }
    if (-not $l -or -not $p) {
        $file = Join-Path $PSScriptRoot 'credentials.json'
        if (Test-Path -LiteralPath $file) {
            try { $json = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json }
            catch { throw "Cannot parse '$file': $($_.Exception.Message)" }
            if (-not $l) { $l = $json.Login }
            if (-not $p) { $p = $json.Password }
        }
    }
    if (-not $l -or -not $p) {
        throw 'No credentials. Pass -Login/-Password, set REMPLUS_LOGIN/REMPLUS_PASSWORD, or create credentials.json next to the script.'
    }
    return @($l, $p)
}

function Get-AuthCookie($Container, [Uri]$Uri) {
    foreach ($c in $Container.GetCookies($Uri)) {
        if ($c.Name -eq '.ASPXAUTH_Cms' -and $c.Value) { return $c }
    }
    return $null
}

function Invoke-Http([scriptblock]$Request, [string]$What) {
    try { $resp = & $Request }
    catch { throw [TransientError]::new("$What request failed (network): $($_.Exception.GetBaseException().Message)") }
    if ([int]$resp.StatusCode -ge 500) { throw [TransientError]::new("$What returned HTTP $([int]$resp.StatusCode).") }
    return $resp
}

# One full login -> read -> logout cycle. Returns the number or throws.
function Get-UsersInOnce([string[]]$Creds) {
    $base = [Uri]$BaseUrl
    $clubUrl = [Uri]::new($base, '/na-terenie-klubu')

    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.CookieContainer = New-Object System.Net.CookieContainer
    $handler.UseCookies = $true
    $handler.AllowAutoRedirect = $false   # we inspect redirects ourselves
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(30)
    $h = $client.DefaultRequestHeaders
    [void]$h.TryAddWithoutValidation('User-Agent', $UserAgent)
    [void]$h.TryAddWithoutValidation('Accept', 'text/html')
    [void]$h.TryAddWithoutValidation('Accept-Language', 'pl-PL')
    # Accept-Encoding: gzip, deflate is added by the handler because of AutomaticDecompression.

    $loggedIn = $false
    try {
        # --- 1. Login ---
        $loginUrl = [Uri]::new($base, '/Login/SystemLogin?returnUrl=' + [Uri]::EscapeDataString($clubUrl.AbsoluteUri))
        $form = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        $form['Login'] = $Creds[0]
        $form['Password'] = $Creds[1]
        $form['Direct'] = ''
        $form['SubmitCredentials'] = 'Zaloguj si' + [char]0x0119   # "Zaloguj się" (kept ASCII for PS 5.1)
        $content = New-Object System.Net.Http.FormUrlEncodedContent($form)

        $resp = Invoke-Http { $client.PostAsync($loginUrl, $content).GetAwaiter().GetResult() } 'Login'
        $status = [int]$resp.StatusCode
        $authCookie = Get-AuthCookie $handler.CookieContainer $base
        if ($status -ne 302 -or -not $authCookie) {
            $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $hint = ''
            $m = [regex]::Match($body, '<(?:span|div|li)[^>]*class="[^"]*(?:validation|error)[^"]*"[^>]*>(.*?)</', 'Singleline,IgnoreCase')
            if ($m.Success) { $hint = ' Server says: ' + ([regex]::Replace($m.Groups[1].Value, '<[^>]+>', '')).Trim() }
            throw "Login failed (HTTP $status, auth cookie $(if ($authCookie) {'present'} else {'missing'})). Check credentials.$hint"
        }
        $loggedIn = $true

        # --- 2. Fetch club page ---
        $resp = Invoke-Http { $client.GetAsync($clubUrl).GetAwaiter().GetResult() } 'Club page'
        $status = [int]$resp.StatusCode
        if ($status -ge 300 -and $status -lt 400) {
            throw "Club page redirected to '$($resp.Headers.Location)' - session not accepted."
        }
        if ($status -ne 200) { throw "Club page returned HTTP $status." }

        $html = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $m = [regex]::Match($html, '<span\s+id="usersIn"\s*>\s*(\d+)\s*</span>', 'IgnoreCase')
        if (-not $m.Success) {
            if ($html -match 'id="usersIn"') { throw 'Found span#usersIn but its content is not a number.' }
            throw 'span#usersIn not found on the club page (page layout changed or not logged in).'
        }
        return [int]$m.Groups[1].Value
    }
    finally {
        # --- 4. Logout ---
        if ($loggedIn) {
            try {
                $resp = $client.GetAsync([Uri]::new($base, '/Login/LogOut')).GetAwaiter().GetResult()
                if ([int]$resp.StatusCode -ge 400) { Write-Warn "Logout returned HTTP $([int]$resp.StatusCode)." }
            }
            catch { Write-Warn "Logout failed: $($_.Exception.GetBaseException().Message)" }
        }
        $client.Dispose()
    }
}

function Add-CsvRow([string]$Path, [string]$Timestamp, $UsersIn, [string]$ErrorText) {
    $full = [IO.Path]::GetFullPath($Path)
    $dir = [IO.Path]::GetDirectoryName($full)
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if (-not (Test-Path -LiteralPath $full)) {
        [IO.File]::WriteAllText($full, "timestamp,users_in,error`r`n", $utf8)
    }
    $err = ''
    if ($ErrorText) { $err = '"' + ($ErrorText -replace '[\r\n]+', ' ' -replace '"', '""') + '"' }
    [IO.File]::AppendAllText($full, "$Timestamp,$UsersIn,$err`r`n", $utf8)
}

# ---------------- main ----------------
$exitCode = 1
$usersIn = ''
$errorText = $null

try {
    # Windows PowerShell 5.1 (.NET Framework) may not enable TLS 1.2 by default.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.Net.Http

    $creds = Resolve-Credentials

    if ($MaxJitterSeconds -gt 0) { Start-Sleep -Milliseconds (Get-Random -Minimum 0 -Maximum ($MaxJitterSeconds * 1000)) }

    try { $usersIn = Get-UsersInOnce $creds }
    catch [TransientError] {
        Write-Warn "$($_.Exception.Message) Retrying once in $RetryDelaySeconds s."
        Start-Sleep -Seconds $RetryDelaySeconds
        $usersIn = Get-UsersInOnce $creds
    }

    [Console]::Out.WriteLine($usersIn)
    $exitCode = 0
}
catch {
    $errorText = $_.Exception.Message
    $usersIn = ''
    Write-Err $errorText
}

# Timestamp = moment the reading was taken (or failed), local time with UTC offset.
$timestamp = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz', [Globalization.CultureInfo]::InvariantCulture)

if ($CsvPath) {
    try { Add-CsvRow $CsvPath $timestamp $usersIn $errorText }
    catch { Write-Err "Cannot write CSV '$CsvPath': $($_.Exception.Message)"; $exitCode = 1 }
}

exit $exitCode
