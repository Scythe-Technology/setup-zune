#Requires -Version 5.1
param(
    [string]$Version = $(if ($env:ZUNE_VERSION) { $env:ZUNE_VERSION } else { "latest" })
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Repo = "Scythe-Technology/zune"
$GitHub = "https://github.com"

$Arch = switch ($env:PROCESSOR_ARCHITECTURE) {
    "AMD64" { "x86_64" }
    "ARM64" { "aarch64" }
    default { throw "unsupported architecture: $env:PROCESSOR_ARCHITECTURE" }
}

$Platform = "windows-$Arch-gnu"

if ([string]::IsNullOrWhiteSpace($Version) -or $Version -eq "latest") {
    $LatestUrl = "$GitHub/$Repo/releases/latest"
    $Request = [System.Net.HttpWebRequest]::Create($LatestUrl)
    $Request.AllowAutoRedirect = $false
    $Request.UserAgent = "setup-zune"
    $Response = $null
    try {
        try {
            $Response = $Request.GetResponse()
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $Response = $_.Exception.Response
            } else {
                throw
            }
        }
        $Location = $Response.Headers["Location"]
    } finally {
        if ($Response) { $Response.Close() }
    }

    if ($Location -match "/releases/tag/([^/?#]+)") {
        $Tag = $Matches[1]
    } else {
        throw "failed to resolve latest zune release"
    }
} else {
    if ($Version -notmatch '^[A-Za-z0-9._+-]+$' -or $Version.Contains("..")) {
        throw "invalid version: $Version"
    }
    if ($Version -match '^[0-9]') {
        $Tag = "v$Version"
    } else {
        $Tag = $Version
    }
}

$VerNoV = if ($Tag.StartsWith("v")) { $Tag.Substring(1) } else { $Tag }
$Parts = $VerNoV -split "\."
$Minor = 0
$IsLegacy = ($Parts.Length -ge 2) -and ($Parts[0] -eq "0") -and ([int]::TryParse($Parts[1], [ref]$Minor)) -and ($Minor -lt 6)
if ($IsLegacy) {
    $AssetName = "zune-$VerNoV-windows-$Arch.zip"
} else {
    $AssetName = "zune-$Platform.zip"
}

$DownloadUrl = "$GitHub/$Repo/releases/download/$Tag/$AssetName"

$ZuneDir = Join-Path $env:USERPROFILE ".zune"
$RuntimeDir = Join-Path $ZuneDir "runtime"
New-Item -ItemType Directory -Path $ZuneDir -Force | Out-Null

$TempZip = Join-Path $env:TEMP "zune-install-$PID.zip"
$TempDir = Join-Path $ZuneDir ".runtime.$PID.tmp"

Write-Host "Installing zune $Tag ($Platform)..."

try {
    Invoke-WebRequest -Uri $DownloadUrl -OutFile $TempZip -UseBasicParsing

    if (Test-Path -LiteralPath $TempDir) { Remove-Item -LiteralPath $TempDir -Recurse -Force }
    Expand-Archive -Path $TempZip -DestinationPath $TempDir -Force

    if (-not (Test-Path -LiteralPath (Join-Path $TempDir "zune.exe"))) {
        throw "zune.exe not found inside archive"
    }

    if (Test-Path -LiteralPath $RuntimeDir) {
        Remove-Item -LiteralPath $RuntimeDir -Recurse -Force
    }
    Move-Item -LiteralPath $TempDir -Destination $RuntimeDir
} finally {
    if (Test-Path -LiteralPath $TempZip) { Remove-Item -LiteralPath $TempZip -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $TempDir) { Remove-Item -LiteralPath $TempDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
if ($env:GITHUB_PATH) {
    [System.IO.File]::AppendAllText($env:GITHUB_PATH, "$RuntimeDir`n", $Utf8NoBom)
}
if ($env:GITHUB_OUTPUT) {
    [System.IO.File]::AppendAllText($env:GITHUB_OUTPUT, "version=$Tag`npath=$RuntimeDir`n", $Utf8NoBom)
}

Write-Host "Installed zune $Tag ($Platform) to $RuntimeDir"
