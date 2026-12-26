param(
    [string]$Root = $PSScriptRoot,
    [switch]$All
)

Clear-Host
$ErrorActionPreference = 'Stop'

Get-Command git -ErrorAction Stop | Out-Null

function Find-Repos($Path) {
    if (Test-Path -LiteralPath (Join-Path $Path '.git')) {
        Write-Progress -Activity 'Discovering repositories' -Status $Path
        $Path
    }

    foreach ($d in Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction Continue) {
        if ($d.Name -in @('.git', '.vs', 'bin', 'obj', 'node_modules')) {
            continue
        }

        if ($d.LinkType -in @('Junction', 'SymbolicLink')) {
            continue
        }

        Find-Repos $d.FullName
    }
}

# Discover repositories
$timer = [System.Diagnostics.Stopwatch]::StartNew()

$repos = @(Find-Repos (Resolve-Path -LiteralPath $Root).Path | Sort-Object -Unique)

Write-Progress -Activity 'Discovering repositories' -Completed
Write-Host "Discovered $($repos.Count) repositories in $($timer.Elapsed.TotalSeconds.ToString('F1')) seconds."
Write-Host ''

# Check repositories
$timer.Restart()
$i = 0

$rows = @(foreach ($repo in $repos) {
    $i++

    Write-Progress -Activity 'Checking repositories' `
        -Status "$i/$($repos.Count): $repo" `
        -PercentComplete (100 * $i / $repos.Count)

    $status = @(git --no-optional-locks -C $repo status --porcelain=v1 --branch --untracked-files=normal 2>&1)

    if ($LASTEXITCODE -ne 0) {
        [pscustomobject]@{
            Repository = $repo
            Changes    = $null
            Ahead      = $null
            Behind     = $null
            Status     = "ERROR: $($status -join ' ')"
        }
        continue
    }

    $header = [string]$status[0]
    $changes = @($status | Select-Object -Skip 1).Count

    $ahead = 0
    $behind = 0

    if ($header -match 'ahead (\d+)') {
        $ahead = [int]$Matches[1]
    }

    if ($header -match 'behind (\d+)') {
        $behind = [int]$Matches[1]
    }

    $state = @()

    if ($changes) { $state += 'Dirty' }
    if ($ahead)   { $state += 'Ahead' }
    if ($behind)  { $state += 'Behind' }

    if ($header -notmatch '\.\.\.') {
        $state += 'No upstream / detached / unborn'
    }

    if (!$state) {
        $state = @('Clean')
    }

    [pscustomobject]@{
        Repository = $repo
        Changes    = $changes
        Ahead      = $ahead
        Behind     = $behind
        Status     = $state -join ', '
    }
})

Write-Progress -Activity 'Checking repositories' -Completed

$rows |
    Where-Object { $All -or $_.Status -ne 'Clean' } |
    Format-Table -AutoSize -Wrap

$dirty  = @($rows | Where-Object Changes -gt 0).Count
$ahead  = @($rows | Where-Object Ahead -gt 0).Count
$behind = @($rows | Where-Object Behind -gt 0).Count
$errors = @($rows | Where-Object Status -like 'ERROR:*').Count

Write-Host "Repositories: $($rows.Count) | Dirty: $dirty | Ahead: $ahead | Behind: $behind | Errors: $errors"
Write-Host "Git checks completed in $($timer.Elapsed.TotalSeconds.ToString('F1')) seconds."
Write-Host 'Remote comparisons use local tracking refs; no fetch performed.'
Write-Host ''