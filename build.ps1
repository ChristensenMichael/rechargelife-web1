<#
.SYNOPSIS
    Bygger fælles HTML-partials (header, footer, modal m.fl.) ind i alle sider på b2b.rechargelife.dk (både rod og /en/).

.DESCRIPTION
    Scriptet scanner HTML-filer i rodmappen og (når den oprettes) i undermappen /en/.
    Det finder alle start/slut-blokke på formen:
        <!-- PARTIAL:DA-header -->
        ...
        <!-- /PARTIAL:DA-header -->
    og erstatter indholdet imellem dem med den tilsvarende fil fra _partials/ (f.eks. _partials/DA-header.html).

    Scriptet kan køres igen og igen uden bivirkninger og gemmer altid i ren UTF-8 uden BOM.

.EXAMPLE
    .\build.ps1
    # powershell -ExecutionPolicy Bypass -File .\build.ps1
    Opdaterer alle HTML-filer med de nyeste partials.

.EXAMPLE
    .\build.ps1 -DryRun
    Viser hvilke filer og partials der ville blive opdateret, uden at skrive til disk.
#>

param(
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$rootDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$partialsDir = Join-Path $rootDir "_partials"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $partialsDir -PathType Container)) {
    Write-Host "FEJL: Mappen '_partials' blev ikke fundet i: $rootDir" -ForegroundColor Red
    Write-Host "Opret mappen '_partials' og læg f.eks. DA-header.html, DA-footer.html og DA-modal.html deri." -ForegroundColor Yellow
    exit 1
}

# Indlæs alle .html-filer fra _partials i hukommelsen
$partialCache = @{}
Get-ChildItem -LiteralPath $partialsDir -Filter "*.html" -File | ForEach-Object {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($_.Name)
    $raw = [System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8)
    $partialCache[$name] = $raw.Trim()
}

if ($partialCache.Count -eq 0) {
    Write-Host "ADVARSEL: Ingen .html-filer fundet i '_partials'." -ForegroundColor Yellow
    exit 0
}

Write-Host "Fundne partials ($($partialCache.Count)): $($partialCache.Keys -join ', ')" -ForegroundColor Cyan

# Find målfiler i roden samt i /en/ (hvis mappen findes)
$targetFiles = New-Object System.Collections.Generic.List[System.IO.FileInfo]

Get-ChildItem -LiteralPath $rootDir -Filter "*.html" -File | ForEach-Object {
    $targetFiles.Add($_)
}

$enDir = Join-Path $rootDir "en"
if (Test-Path -LiteralPath $enDir -PathType Container) {
    Get-ChildItem -LiteralPath $enDir -Filter "*.html" -File | ForEach-Object {
        $targetFiles.Add($_)
    }
}

if ($targetFiles.Count -eq 0) {
    Write-Host "Ingen HTML-filer fundet i roden eller i /en/." -ForegroundColor Yellow
    exit 0
}

# Matcher <!-- PARTIAL:navn --> ... <!-- /PARTIAL:navn --> (både tomme og allerede udfyldte blokke)
$pairRegex = New-Object System.Text.RegularExpressions.Regex(
    '(?<indent>[ \t]*)<!--\s*PARTIAL:(?<name>[A-Za-z0-9_-]+)\s*-->.*?<!--\s*/PARTIAL:\k<name>\s*-->',
    [System.Text.RegularExpressions.RegexOptions]::Singleline
)

function Format-PartialBlock {
    param(
        [string]$Name,
        [string]$Indent,
        [string]$Content,
        [string]$Eol
    )

    $normalized = $Content -replace "`r`n", "`n"
    $lines = $normalized -split "`n"
    $indentedBody = ($lines | ForEach-Object {
        if ($_ -eq "") { "" } else { "$Indent$_" }
    }) -join $Eol

    return "${Indent}<!-- PARTIAL:${Name} -->${Eol}${indentedBody}${Eol}${Indent}<!-- /PARTIAL:${Name} -->"
}

$updatedCount = 0
$unchangedCount = 0
$warningCount = 0

foreach ($file in $targetFiles) {
    $relPath = $file.FullName.Substring($rootDir.Length).TrimStart('\', '/')
    $original = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)

    # Bevar filens eksisterende linjeskift (CRLF eller LF) for rene Git-diffs
    $eol = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }

    $replacedNames = New-Object System.Collections.Generic.List[string]
    $missingNames = New-Object System.Collections.Generic.List[string]

    $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{
        param($match)
        $pName = $match.Groups["name"].Value
        $pIndent = $match.Groups["indent"].Value

        if ($partialCache.ContainsKey($pName)) {
            $replacedNames.Add($pName)
            return Format-PartialBlock -Name $pName -Indent $pIndent -Content $partialCache[$pName] -Eol $eol
        } else {
            $missingNames.Add($pName)
            return $match.Value
        }
    }

    $updated = $pairRegex.Replace($original, $evaluator)

    if ($missingNames.Count -gt 0) {
        $uniqueMissing = ($missingNames | Select-Object -Unique) -join ", "
        Write-Host "  [ADVARSEL] ${relPath}: Mangler partial-fil i _partials/ for: $uniqueMissing" -ForegroundColor Yellow
        $warningCount++
    }

    if ($updated -ne $original) {
        $uniqueReplaced = ($replacedNames | Select-Object -Unique) -join ", "
        if ($DryRun) {
            Write-Host "  [DRY-RUN] Ville opdatere ${relPath} ($uniqueReplaced)" -ForegroundColor Magenta
        } else {
            [System.IO.File]::WriteAllText($file.FullName, $updated, $utf8NoBom)
            Write-Host "  [OPDATERET] ${relPath} ($uniqueReplaced)" -ForegroundColor Green
        }
        $updatedCount++
    } else {
        $unchangedCount++
    }
}

Write-Host ""
if ($DryRun) {
    Write-Host "Dry-run færdig: $updatedCount fil(er) ville blive opdateret, $unchangedCount uændret, $warningCount advarsel/advarsler." -ForegroundColor Cyan
} else {
    Write-Host "Build færdig: $updatedCount fil(er) opdateret, $unchangedCount uændret, $warningCount advarsel/advarsler." -ForegroundColor Cyan
}
