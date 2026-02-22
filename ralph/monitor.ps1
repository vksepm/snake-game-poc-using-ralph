# Ralph Monitor - Live status dashboard
# Displays project status in real-time
param(
    [Parameter(Position=0)]
    [string]$ProjectName,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot

. "$ScriptDir\lib\utils.ps1"

$REFRESH_INTERVAL = 5

function Show-Help {
    @"
Ralph Monitor - Live status dashboard

Usage: .\monitor.ps1 <project-name>

Arguments:
    project-name    Name of the Ralph project to monitor

Examples:
    .\monitor.ps1 signals

Press Ctrl+C to exit.
"@
}

# Draw progress bar
function Write-ProgressBar {
    param([int]$Current, [int]$Total, [int]$Width = 30)

    if ($Total -eq 0) {
        $bar = ' ' * $Width
        Write-Host "[$bar] 0%" -NoNewline
        return
    }

    $percent = [int]($Current * 100 / $Total)
    $filled  = [int]($Current * $Width / $Total)
    $empty   = $Width - $filled

    $filledStr = [string]::new([char]0x2588, $filled)   # full block
    $emptyStr  = [string]::new([char]0x2591, $empty)    # light shade
    Write-Host "[$filledStr$emptyStr] $percent%" -NoNewline
}

# Get circuit breaker status with color
function Get-CircuitStatusColored {
    param([string]$ProjectDir)
    $cbFile = Join-Path $ProjectDir '.circuit_breaker.json'
    if (-not (Test-Path $cbFile)) {
        Write-Host 'CLOSED' -ForegroundColor Green -NoNewline
        Write-Host ' ' -NoNewline
        return
    }
    $data = Get-Content -Raw $cbFile | ConvertFrom-Json
    switch ($data.state) {
        'CLOSED'    { Write-Host 'CLOSED' -ForegroundColor Green -NoNewline }
        'HALF_OPEN' { Write-Host 'HALF_OPEN' -ForegroundColor Yellow -NoNewline }
        'OPEN'      { Write-Host 'OPEN' -ForegroundColor Red -NoNewline }
        default     { Write-Host 'UNKNOWN' -ForegroundColor Blue -NoNewline }
    }
}

# Get status with color
function Write-StatusColored {
    param([string]$StatusValue)
    switch ($StatusValue) {
        'running'  { Write-Host 'RUNNING'  -ForegroundColor Green -NoNewline }
        'success'  { Write-Host 'SUCCESS'  -ForegroundColor Green -NoNewline }
        'complete' { Write-Host 'COMPLETE' -ForegroundColor Green -NoNewline }
        'error'    { Write-Host 'ERROR'    -ForegroundColor Red   -NoNewline }
        'halted'   { Write-Host 'HALTED'   -ForegroundColor Red   -NoNewline }
        'created'  { Write-Host 'CREATED'  -ForegroundColor Blue  -NoNewline }
        default    { Write-Host $StatusValue -ForegroundColor Yellow -NoNewline }
    }
}

# Display dashboard
function Show-Dashboard {
    param([string]$Name)
    $projectDir   = Join-Path $ScriptDir "projects\$Name"
    $statusFile   = Join-Path $projectDir 'status.json'
    $prdFile      = Join-Path $projectDir 'prd.json'
    $analysisFile = Join-Path $projectDir '.last_analysis.json'

    Clear-Host

    # Header
    Write-Host ''
    Write-Host ([string]::new([char]0x2550, 56)) -ForegroundColor Magenta
    Write-Host "                    RALPH MONITOR - $Name" -ForegroundColor Cyan
    Write-Host ([string]::new([char]0x2550, 56)) -ForegroundColor Magenta
    Write-Host ''

    if (-not (Test-Path $statusFile)) {
        Write-Host 'Waiting for Ralph to start...' -ForegroundColor Yellow
        Write-Host ''
        Write-Host "Run: .\ralph\start.ps1 $Name"
        return
    }

    $data = Get-Content -Raw $statusFile | ConvertFrom-Json

    # Main status
    Write-Host '  Status:        ' -ForegroundColor Blue -NoNewline
    Write-StatusColored $data.status
    Write-Host ''
    Write-Host "  Loop:          #$($data.loop_count)" -ForegroundColor Blue
    Write-Host "  Current Story: $($data.current_story)" -ForegroundColor Blue
    Write-Host ''

    # Progress
    Write-Host "  Progress:      $($data.stories_complete) / $($data.stories_total) stories" -ForegroundColor Blue
    Write-Host '                 ' -NoNewline
    Write-ProgressBar -Current ([int]$data.stories_complete) -Total ([int]$data.stories_total)
    Write-Host ''
    Write-Host ''

    # Rate limiting
    Write-Host "  API Calls:     $($data.calls_this_hour) / $($data.max_calls_per_hour) this hour" -ForegroundColor Blue
    Write-Host '                 ' -NoNewline
    Write-ProgressBar -Current ([int]$data.calls_this_hour) -Total ([int]$data.max_calls_per_hour)
    Write-Host ''
    Write-Host ''

    # Circuit breaker
    Write-Host '  Circuit:       ' -ForegroundColor Blue -NoNewline
    Get-CircuitStatusColored -ProjectDir $projectDir
    Write-Host ''
    Write-Host ''

    # Last analysis
    if (Test-Path $analysisFile) {
        Write-Host ([string]::new([char]0x2500, 56)) -ForegroundColor Magenta
        Write-Host '  Last Analysis' -ForegroundColor Cyan
        Write-Host ''

        $analysis = Get-Content -Raw $analysisFile | ConvertFrom-Json
        Write-Host "  Tests:         $($analysis.tests_status)"
        Write-Host "  Work Type:     $($analysis.work_type)"
        Write-Host "  Files Changed: $($analysis.files_modified)"
        Write-Host "  Exit Signal:   $($analysis.exit_signal)"
    }

    # Stories
    Write-Host ''
    Write-Host ([string]::new([char]0x2500, 56)) -ForegroundColor Magenta
    Write-Host '  Stories' -ForegroundColor Cyan
    Write-Host ''

    if (Test-Path $prdFile) {
        $prdData = $null
        try { $prdData = Get-Content -Raw $prdFile | ConvertFrom-Json } catch {}

        if ($prdData -and $prdData.branchName) {
            Write-Host "  Branch: $($prdData.branchName)" -ForegroundColor Blue
            Write-Host ''
        }

        $stories = @()
        if ($prdData) {
            $stories = if ($prdData.userStories) { @($prdData.userStories) } else { @($prdData) }
        }

        # Show incomplete stories (max 5)
        $pendingStories = $stories | Where-Object { $_.passes -eq $false } |
            Sort-Object { if ($_.priority) { [int]$_.priority } else { 999 } } |
            Select-Object -First 5
        if ($pendingStories) {
            Write-Host 'Pending:' -ForegroundColor Yellow
            foreach ($s in $pendingStories) {
                $p = if ($s.priority) { $s.priority } else { '?' }
                $storyText = if ($s.story.Length -gt 40) { $s.story.Substring(0, 40) } else { $s.story }
                Write-Host "  o [$($s.id)] P$p $storyText"
            }
        }

        # Show recently completed (max 3)
        $doneStories = $stories | Where-Object { $_.passes -eq $true } |
            Select-Object -Last 3
        if ($doneStories) {
            Write-Host ''
            Write-Host 'Completed:' -ForegroundColor Green
            foreach ($s in $doneStories) {
                $storyText = if ($s.story.Length -gt 40) { $s.story.Substring(0, 40) } else { $s.story }
                Write-Host "  + [$($s.id)] $storyText"
            }
        }
    }

    # Footer
    Write-Host ''
    Write-Host ([string]::new([char]0x2500, 56)) -ForegroundColor Magenta
    Write-Host "  Last Update:   $($data.timestamp)" -ForegroundColor Blue
    Write-Host "  Refresh:       Every ${REFRESH_INTERVAL}s | Press Ctrl+C to exit" -ForegroundColor Blue
}

# Handle arguments
if ($Help -or $ProjectName -eq '-h' -or $ProjectName -eq '--help') {
    Show-Help
    exit 0
}

if (-not $ProjectName) {
    Show-Help
    exit 1
}

$projectDir = Join-Path $ScriptDir "projects\$ProjectName"
if (-not (Test-Path $projectDir)) {
    Write-Host "Error: Project '$ProjectName' does not exist" -ForegroundColor Red
    exit 1
}

# Main loop with Ctrl+C handling
try {
    while ($true) {
        Show-Dashboard -Name $ProjectName
        Start-Sleep -Seconds $REFRESH_INTERVAL
    }
} finally {
    Write-Host ''
    Write-Host 'Monitor stopped.'
}
