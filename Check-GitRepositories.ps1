param(
    [string]$Root = $PSScriptRoot,
    [switch]$All,
    [switch]$Details,
    [switch]$Full
)

Clear-Host
$ErrorActionPreference = 'Stop'

# Full includes details and commit summaries (no fetch).
if ($Full) { $Details = $true }

Get-Command git -ErrorAction Stop | Out-Null

function Find-Repos($Path) {
    Get-ChildItem -LiteralPath $Path -Filter '.git' -Recurse -Force |
        ForEach-Object { [IO.Path]::GetDirectoryName($_.FullName) } |
        Sort-Object -Unique
}

# Read-only suggestions based on reported Git status.
function Get-RepoSuggestions($Row, $Repos) {
    if ($Row.Status -like 'ERROR:*') {
        if ($Row.Status -match 'bad object HEAD|invalid object|corrupt|missing blob|missing tree') {
            'Git may have a damaged or incomplete repository. Preserve local files, then inspect HEAD and run git fsck --full. Do not reset or re-clone blindly.'
        }
        else {
            'Review the Git error and repository access before attempting any changes.'
        }
        return
    }

    $files = @($Row.DirtyFiles)
    $untracked = @($files | Where-Object { $_ -match '^\?\? ' })
    $tracked = @($files | Where-Object { $_ -notmatch '^\?\? ' })

    if ($untracked.Count) {
        $separator = [string][IO.Path]::DirectorySeparatorChar
        $prefix = $Row.Repository
        if (!$prefix.EndsWith($separator)) { $prefix += $separator }

        $nested = @($Repos | Where-Object {
            $_.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
        })

        foreach ($nestedRepo in $nested) {
            $relative = $nestedRepo.Substring($prefix.Length).Replace('\', '/') + '/'
            foreach ($entry in $untracked) {
                $path = $entry.Substring(3).Trim('"').Replace('\', '/')
                if ($path.EndsWith('/') -and $relative.StartsWith($path, [StringComparison]::OrdinalIgnoreCase)) {
                    "Untracked nested repository: $relative. Decide whether to ignore it, use a submodule or keep it independent. Do not blindly git add it."
                    break
                }
            }
        }

        $generated = @($untracked | Where-Object {
            $_.Substring(3) -match '(?i)(^|/|\\)(bin|obj|debug|release|\.vs)(/|\\)|\.(user|suo|log|cache)"?$'
        })

        if ($generated.Count) {
            'Some untracked files look like build outputs or local IDE files. Review .gitignore; keep any intended source files.'
        }

        'Review untracked paths; add intended files explicitly or ignore unwanted generated/local files.'
    }

    if ($tracked | Where-Object { $_ -match '^(DD|AU|UD|UA|DU|AA|UU) ' }) {
        'Unmerged files detected. Resolve conflicts before committing.'
    }

    if ($tracked | Where-Object { $_ -match '^D|^.D' }) {
        'Tracked files are deleted. Confirm the deletions are intentional before staging, committing or restoring anything.'
    }

    if ($tracked | Where-Object { $_ -match '^.[MDTRC]' }) {
        'Unstaged tracked changes: review git diff before staging.'
    }

    if ($tracked | Where-Object { $_ -match '^[MADRCT]' }) {
        'Staged changes: review git diff --cached before committing.'
    }

    if ($Row.Ahead -gt 0) {
        "Local branch is $($Row.Ahead) commit(s) ahead of its local tracking ref. Review the commits and fetch before deciding whether to push."
    }

    if ($Row.Behind -gt 0) {
        "Local branch is $($Row.Behind) commit(s) behind its local tracking ref. Fetch and review before merging or rebasing."
    }

    if ($Row.Status -match 'No upstream / detached / unborn') {
        'Check git status -sb, git branch -vv and git remote -v. Verify the branch and remote before setting any upstream.'
    }
}

# Display paths relative to the parent of the scan root (e.g. HS4\AKWeather).
$Root = (Resolve-Path -LiteralPath $Root).Path
$displayRoot = [IO.Path]::GetDirectoryName($Root.TrimEnd([IO.Path]::DirectorySeparatorChar))
if (!$displayRoot) { $displayRoot = $Root }

function Get-RepoDisplayPath($Path) {
    [IO.Path]::GetRelativePath($displayRoot, $Path)
}

# Discover repositories
$timer = [System.Diagnostics.Stopwatch]::StartNew()

$repos = @(Find-Repos $Root)

Write-Host "Repository paths relative to: $displayRoot"
Write-Host "Discovered $($repos.Count) repositories in $($timer.Elapsed.TotalSeconds.ToString('F1')) seconds."
Write-Host ''

# Check repositories
$timer.Restart()
$i = 0
$untrackedMode = if ($Details) { "all" } else { "normal" }

$rows = @(foreach ($repo in $repos) {
    $i++

    Write-Progress -Activity 'Checking repositories' `
        -Status "$i/$($repos.Count): $(Get-RepoDisplayPath $repo)" `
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
    Format-Table @{Name='Repository'; Expression={ Get-RepoDisplayPath $_.Repository }}, Changes, Ahead, Behind, Status -AutoSize -Wrap

if ($Details) {
    foreach ($row in $rows | Where-Object Status -ne 'Clean') {
        Write-Host "`n$(Get-RepoDisplayPath $row.Repository) [$($row.Status)]" -ForegroundColor Cyan

        foreach ($file in $row.DirtyFiles) {
            Write-Host "  $file"
        }

        if ($Full) {
            $ranges = @()
            if ($row.Ahead -gt 0) {
                $ranges += @{ Label = 'Local commits not in tracking ref'; Range = '@{upstream}..HEAD' }
            }
            if ($row.Behind -gt 0) {
                $ranges += @{ Label = 'Tracking-ref commits not in local branch'; Range = 'HEAD..@{upstream}' }
            }

            foreach ($entry in $ranges) {
                Write-Host "  $($entry.Label):" -ForegroundColor Green
                $log = @(git --no-optional-locks --no-pager -C $row.Repository log --oneline --stat --no-color $entry.Range 2>&1)
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "    ERROR: $($log -join ' ')" -ForegroundColor Yellow
                }
                else {
                    foreach ($line in $log) {
                        Write-Host "    $line"
                    }
                }
            }
        }

        foreach ($suggestion in Get-RepoSuggestions $row $repos) {
            Write-Host "  Suggestion: $suggestion" -ForegroundColor Yellow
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
