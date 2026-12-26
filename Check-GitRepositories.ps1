param([string]$Root = $PSScriptRoot, [switch]$All)
Clear-Host
$ErrorActionPreference = 'Stop'
Get-Command git -ErrorAction Stop | Out-Null
function Find-Repos($Path) {
    Write-Progress -Activity 'Discovering repositories' -Status $Path
    if (Test-Path -LiteralPath (Join-Path $Path '.git')) { $Path }
    foreach ($d in Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction Continue) {
        if ($d.Name -notin @('.git','.vs','bin','obj','node_modules') -and $d.LinkType -notin @('Junction', 'SymbolicLink')) { Find-Repos $d.FullName }
    }
}
$repos = @(Find-Repos (Resolve-Path -LiteralPath $Root).Path | Sort-Object -Unique)
$rows = @(foreach ($repo in $repos) {
    Write-Host "Checking: $repo"
    $status = @(git --no-optional-locks -C $repo status --porcelain=v1 --branch --untracked-files=normal 2>&1)
    if ($LASTEXITCODE -ne 0) {
        [pscustomobject]@{ Repository=$repo; Changes=$null; Ahead=$null; Behind=$null; Status="ERROR: $($status -join ' ')" }; continue
    }
    $header = [string]$status[0]
    $changes = @($status | Select-Object -Skip 1).Count
    $ahead = 0; $behind = 0
    if ($header -match 'ahead (\d+)') { $ahead = [int]$Matches[1] }
    if ($header -match 'behind (\d+)') { $behind = [int]$Matches[1] }
    $state = @()
    if ($changes) { $state += 'Dirty' }
    if ($ahead) { $state += 'Ahead' }
    if ($behind) { $state += 'Behind' }
    if ($header -notmatch '\.\.\.') { $state += 'No upstream / detached / unborn' }
    if (!$state) { $state = @('Clean') }
    [pscustomobject]@{ Repository=$repo; Changes=$changes; Ahead=$ahead; Behind=$behind; Status=($state -join ', ') }
})
$rows | Where-Object { $All -or $_.Status -ne 'Clean' } | Format-Table -AutoSize -Wrap
Write-Host "Repositories: $($rows.Count) | Dirty: $(@($rows | Where-Object Changes -gt 0).Count) | Ahead: $(@($rows | Where-Object Ahead -gt 0).Count) | Errors: $(@($rows | Where-Object Status -like 'ERROR:*').Count)"
Write-Host 'Remote comparisons use local tracking refs; no fetch performed.'
Write-Host ''
