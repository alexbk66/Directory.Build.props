param(
    [string]$Root = $PSScriptRoot,
    [switch]$All,
    [switch]$Details
)

Clear-Host
$ErrorActionPreference = 'Stop'

Get-Command git -ErrorAction Stop | Out-Null

function Find-Repos($Path) {
    Get-ChildItem -LiteralPath $Path -Filter '.git' -Recurse -Force |
        ForEach-Object { [IO.Path]::GetDirectoryName($_.FullName) } |
        Sort-Object -Unique
}

# Discover repositories
$timer = [System.Diagnostics.Stopwatch]::StartNew()

$repos = @(Find-Repos $Root)

Write-Host "Discovered $($repos.Count) repositories in $($timer.Elapsed.TotalSeconds.ToString('F1')) seconds."
Write-Host ''

# Check repositories
$timer.Restart()
$i = 0
$untrackedMode = if ($Details) { "all" } else { "normal" }

$rows = @(foreach ($repo in $repos) {
    $i++

    Write-Progress -Activity 'Checking repositories' `
        -Status "$i/$($repos.Count): $repo" `
        -PercentComplete (100 * $i / $repos.Count)

    $status = @(git --no-optional-locks -C $repo status --porcelain=v1 --branch --untracked-files=$untrackedMode 2>&1)

    if ($LASTEXITCODE -ne 0) {
        [pscustomobject]@{
            Repository = $repo
            Changes    = $null
            Ahead      = $null
            Behind     = $null
            Status     = "ERROR: $($status -join ' ')"
            DirtyFiles = @()
        }
        continue
    }

    $header = [string]$status[0]
    $dirtyFiles = @($status | Select-Object -Skip 1)
    $changes = $dirtyFiles.Count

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
        DirtyFiles = $dirtyFiles
    }
})

Write-Progress -Activity 'Checking repositories' -Completed

$rows |
    Where-Object { $All -or $_.Status -ne 'Clean' } |
    Format-Table Repository, Changes, Ahead, Behind, Status -AutoSize -Wrap

if ($Details) {
    foreach ($row in $rows | Where-Object Changes -gt 0) {
        Write-Host "`n$($row.Repository)" -ForegroundColor Cyan

        foreach ($file in $row.DirtyFiles) {
            Write-Host "  $file"
        }
    }

    Write-Host ''
}

$dirty  = @($rows | Where-Object Changes -gt 0).Count
$ahead  = @($rows | Where-Object Ahead -gt 0).Count
$behind = @($rows | Where-Object Behind -gt 0).Count
$errors = @($rows | Where-Object Status -like 'ERROR:*').Count

Write-Host "Repositories: $($rows.Count) | Dirty: $dirty | Ahead: $ahead | Behind: $behind | Errors: $errors"
Write-Host "Git checks completed in $($timer.Elapsed.TotalSeconds.ToString('F1')) seconds."
Write-Host 'Remote comparisons use local tracking refs; no fetch performed.'
Write-Host ''
