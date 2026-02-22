# Ralph Start - Main execution loop
param(
    [Parameter(Position=0)]
    [string]$ProjectName,
    [Alias('n')]
    [int]$MaxIterations = 0,
    [Alias('c')]
    [int]$Calls = 100,
    [Alias('t')]
    [int]$Timeout = 20,
    [string]$CompleteToken = '<promise>COMPLETE</promise>',
    [Alias('s')]
    [switch]$Status,
    [Alias('r')]
    [switch]$Reset,
    [Alias('h')]
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
$ScriptDir  = $PSScriptRoot
$RepoRoot   = Split-Path $ScriptDir -Parent

. "$ScriptDir\lib\utils.ps1"
. "$ScriptDir\lib\circuit_breaker.ps1"
. "$ScriptDir\lib\response_analyzer.ps1"

# Configuration
$AgentCmd             = 'agent --print --force'
$MAX_CALLS_PER_HOUR   = $Calls
$CLAUDE_TIMEOUT_MINUTES = $Timeout
$MAX_ITERATIONS       = $MaxIterations
$COMPLETE_TOKEN       = $CompleteToken

# Rate limiting files
$CALL_COUNT_FILE = '.call_count'
$TIMESTAMP_FILE  = '.last_reset'

function Show-Help {
    @"
Ralph Start - Run the autonomous development loop

Usage: .\start.ps1 <project-name> [OPTIONS]

Arguments:
    project-name    Name of the Ralph project to run

Options:
    -MaxIterations N, -n N   Max loop iterations (default: 0 = unlimited)
    -Calls NUM, -c NUM       Max calls per hour (default: $MAX_CALLS_PER_HOUR)
    -Timeout MIN, -t MIN     Agent timeout in minutes (default: $CLAUDE_TIMEOUT_MINUTES)
    -CompleteToken STR       Token that signals project completion
                             (default: $COMPLETE_TOKEN)
    -Status, -s              Show project status and exit
    -Reset, -r               Reset circuit breaker and continue
    -Help, -h                Show this help

Examples:
    .\start.ps1 signals                    # Run unlimited until complete
    .\start.ps1 signals -n 5              # Run max 5 iterations
    .\start.ps1 signals -Status           # Show current status
    .\start.ps1 signals -Reset            # Reset circuit breaker

Environment Variables:
    MAX_ITERATIONS          Override max iterations
    MAX_CALLS_PER_HOUR      Override rate limit
    CLAUDE_TIMEOUT_MINUTES  Override Agent timeout
    COMPLETE_TOKEN          Override completion token
"@
}

# Apply environment variable overrides
if ($env:MAX_ITERATIONS)          { $MAX_ITERATIONS       = [int]$env:MAX_ITERATIONS }
if ($env:MAX_CALLS_PER_HOUR)      { $MAX_CALLS_PER_HOUR   = [int]$env:MAX_CALLS_PER_HOUR }
if ($env:CLAUDE_TIMEOUT_MINUTES)  { $CLAUDE_TIMEOUT_MINUTES = [int]$env:CLAUDE_TIMEOUT_MINUTES }
if ($env:COMPLETE_TOKEN)          { $COMPLETE_TOKEN       = $env:COMPLETE_TOKEN }

# Initialize rate limiting
function Initialize-RateLimiting {
    param([string]$ProjectDir)
    $currentHour   = (Get-Date).ToString('yyyyMMddHH')
    $countFile     = Join-Path $ProjectDir $CALL_COUNT_FILE
    $tsFile        = Join-Path $ProjectDir $TIMESTAMP_FILE
    $lastResetHour = ''

    if (Test-Path $tsFile) { $lastResetHour = (Get-Content $tsFile).Trim() }

    if ($currentHour -ne $lastResetHour) {
        '0' | Set-Content -Path $countFile -Encoding utf8
        $currentHour | Set-Content -Path $tsFile -Encoding utf8
        Write-Log 'INFO' 'Rate limit counter reset for new hour'
    }
}

# Check if we can make another call
function Test-CanMakeCall {
    param([string]$ProjectDir)
    $countFile = Join-Path $ProjectDir $CALL_COUNT_FILE
    $callsMade = 0
    if (Test-Path $countFile) { $callsMade = [int](Get-Content $countFile).Trim() }
    return $callsMade -lt $MAX_CALLS_PER_HOUR
}

# Increment call counter
function Step-CallCounter {
    param([string]$ProjectDir)
    $countFile = Join-Path $ProjectDir $CALL_COUNT_FILE
    $callsMade = 0
    if (Test-Path $countFile) { $callsMade = [int](Get-Content $countFile).Trim() }
    $callsMade++
    "$callsMade" | Set-Content -Path $countFile -Encoding utf8
    return $callsMade
}

# Wait for rate limit reset
function Wait-ForRateReset {
    param([string]$ProjectDir)
    $countFile = Join-Path $ProjectDir $CALL_COUNT_FILE
    $callsMade = 0
    if (Test-Path $countFile) { $callsMade = [int](Get-Content $countFile).Trim() }

    Write-Log 'WARN' "Rate limit reached ($callsMade/$MAX_CALLS_PER_HOUR). Waiting for reset..."

    $waitTime = Get-SecondsUntilNextHour
    Write-Log 'INFO' "Sleeping for $(Format-Duration $waitTime) until next hour..."

    while ($waitTime -gt 0) {
        Write-Host "`rTime until reset: $(Format-Duration $waitTime)   " -NoNewline -ForegroundColor Yellow
        Start-Sleep -Seconds 1
        $waitTime--
    }
    Write-Host ''

    '0' | Set-Content -Path $countFile -Encoding utf8
    (Get-Date).ToString('yyyyMMddHH') | Set-Content -Path (Join-Path $ProjectDir $TIMESTAMP_FILE) -Encoding utf8
    Write-Log 'SUCCESS' 'Rate limit reset! Ready for new calls.'
}

# Update status file
function Update-ProjectStatus {
    param(
        [string]$ProjectDir,
        [int]$LoopCount,
        [string]$StatusValue,
        [string]$CurrentStory = ''
    )

    $prdFile   = Join-Path $ProjectDir 'prd.json'
    $complete  = Get-CompleteStoryCount -PrdFile $prdFile
    $total     = Get-TotalStoryCount -PrdFile $prdFile
    $countFile = Join-Path $ProjectDir $CALL_COUNT_FILE
    $callsVal  = 0
    if (Test-Path $countFile) { $callsVal = [int](Get-Content $countFile).Trim() }

    $statusObj = @{
        timestamp          = Get-IsoTimestamp
        status             = $StatusValue
        loop_count         = $LoopCount
        current_story      = $CurrentStory
        stories_complete   = $complete
        stories_total      = $total
        calls_this_hour    = $callsVal
        max_calls_per_hour = $MAX_CALLS_PER_HOUR
    }
    $statusObj | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $ProjectDir 'status.json') -Encoding utf8
}

# Generate the FULL prompt with ALL stories
function New-FullPrompt {
    param([string]$ProjectDir)

    $promptTemplate     = Get-Content -Raw (Join-Path $ProjectDir 'PROMPT.md')

    $prdFile = Join-Path $ProjectDir 'prd.json'
    $complete   = Get-CompleteStoryCount -PrdFile $prdFile
    $total      = Get-TotalStoryCount -PrdFile $prdFile
    $incomplete = $total - $complete

    $branchName = Get-BranchName -PrdFile $prdFile
    $branchInfo = ''
    $branchWarning = ''
    if ($branchName) {
        $branchInfo = "**Branch:** ``$branchName``"
        $branchWarning = @"

## BRANCH RESTRICTION

**You are ONLY allowed to push to branch: ``$branchName``**
- DO NOT switch to any other branch, do not create new branches.
- DO NOT push to main, master, or any branch other than ``$branchName``
"@
    }

    # Use forward slashes for the project path in the prompt
    $projectDirForPrompt = $ProjectDir -replace '\\', '/'

    @"
$promptTemplate

---

## Project Files

| File | Description |
|------|-------------|
| $projectDirForPrompt/prd.md | Full PRD with context |
| $projectDirForPrompt/prd.json | User stories (``passes: false`` = incomplete) |
| $projectDirForPrompt/progress.txt | What previous iterations accomplished |
| $projectDirForPrompt/requirements.md | Technical requirements |

$branchInfo
**Progress: $complete/$total complete ($incomplete remaining)**
$branchWarning

## Completion Token

When ALL user stories have ``passes: true``, reply with:
$COMPLETE_TOKEN

---

Now, follow the instructions above and implement the next incomplete story (lowest priority number that has ``passes: false``). STOP after completing ONE story.
"@
}

# Execute Agent with FULL context
# Returns: 0=success, 1=error, 2=project complete, 3=API limit, 4=timeout, 5=usage limit
function Invoke-Agent {
    param(
        [string]$ProjectDir,
        [int]$LoopCount
    )

    $maxTimeoutRetries = 2
    $timeoutAttempt    = 0

    Write-Log 'LOOP' "Executing Agent (Loop #$LoopCount)"

    $promptContent  = New-FullPrompt -ProjectDir $ProjectDir
    $timeoutSeconds = $CLAUDE_TIMEOUT_MINUTES * 60

    Push-Location $RepoRoot

    try {
        while ($true) {
            $timeoutAttempt++
            $timestamp  = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
            $outputFile = Join-Path $ProjectDir "logs\agent_${timestamp}.log"

            if ($timeoutAttempt -gt 1) {
                Write-Log 'INFO' "Timeout retry $($timeoutAttempt - 1)/$maxTimeoutRetries (timeout: ${CLAUDE_TIMEOUT_MINUTES}m)..."
            } else {
                Write-Log 'INFO' "Starting Agent (timeout: ${CLAUDE_TIMEOUT_MINUTES}m)..."
            }

            # Execute agent as a background job with timeout
            $job = Start-Job -ScriptBlock {
                param($prompt, $cmd)
                $prompt | & cmd /c $cmd 2>&1
            } -ArgumentList $promptContent, $AgentCmd

            $finished = $job | Wait-Job -Timeout $timeoutSeconds

            if ($finished) {
                # Job completed within timeout
                $jobOutput = Receive-Job $job
                Remove-Job $job -Force -ErrorAction SilentlyContinue

                $jobOutput | Set-Content -Path $outputFile -Encoding utf8

                # Check for usage limit first
                if (Test-UsageLimit -OutputFile $outputFile) {
                    Write-Log 'WARN' 'Agent out of extra usage - detected limit message'
                    return 5
                }

                if ($job.State -eq 'Failed') {
                    Write-Log 'ERROR' "Agent execution failed"

                    # Check for API limit
                    $content = Get-Content -Raw $outputFile -ErrorAction SilentlyContinue
                    if ($content -match '5.*hour.*limit|limit.*reached|usage.*limit') {
                        Write-Log 'ERROR' 'Agent API 5-hour usage limit reached'
                        return 3
                    }
                    return 1
                }

                Write-Log 'SUCCESS' 'Agent execution completed'

                # Check for project completion token
                $content = Get-Content -Raw $outputFile
                if ($content -match [regex]::Escape($COMPLETE_TOKEN)) {
                    Write-Log 'SUCCESS' 'Agent signaled PROJECT COMPLETE!'
                    return 2
                }

                # Analyze response
                Invoke-ResponseAnalysis -OutputFile $outputFile -ProjectDir $ProjectDir | Out-Null

                # Get analysis details
                $filesModified = Get-AnalysisResult -ProjectDir $ProjectDir -Field 'files_modified'
                $hasErrors     = Get-AnalysisResult -ProjectDir $ProjectDir -Field 'has_errors'
                $errorMessage  = Get-AnalysisResult -ProjectDir $ProjectDir -Field 'error_message'
                $exitSignal    = Get-AnalysisResult -ProjectDir $ProjectDir -Field 'exit_signal'
                $outputLength  = (Get-Item $outputFile).Length

                $hasErrorsStr = if ($hasErrors -eq $true) { 'true' } else { 'false' }
                $null = Save-LoopResult -ProjectDir $ProjectDir -LoopCount $LoopCount `
                    -FilesChanged ([int]($filesModified -as [int])) `
                    -HasErrors $hasErrorsStr `
                    -OutputLength $outputLength `
                    -ErrorMessage ([string]$errorMessage)

                Write-AnalysisSummary -ProjectDir $ProjectDir

                if ($exitSignal -eq $true -or $exitSignal -eq 'true') {
                    Write-Log 'SUCCESS' 'Agent signaled loop completion'
                }

                return 0
            } else {
                # Timeout
                Stop-Job $job -ErrorAction SilentlyContinue
                $partialOutput = Receive-Job $job -ErrorAction SilentlyContinue
                Remove-Job $job -Force -ErrorAction SilentlyContinue

                if ($partialOutput) {
                    $partialOutput | Set-Content -Path $outputFile -Encoding utf8
                }

                # Check for usage limit in partial output
                if ((Test-Path $outputFile) -and (Test-UsageLimit -OutputFile $outputFile)) {
                    Write-Log 'WARN' 'Agent out of extra usage - detected limit message'
                    return 5
                }

                if ($timeoutAttempt -le $maxTimeoutRetries) {
                    Write-Log 'WARN' "Agent timed out after ${CLAUDE_TIMEOUT_MINUTES} minutes (attempt $timeoutAttempt/$($maxTimeoutRetries + 1))"
                    Write-Log 'INFO' 'Retrying in 10 seconds...'
                    Start-Sleep -Seconds 10
                    continue
                } else {
                    Write-Log 'ERROR' "Agent timed out after ${CLAUDE_TIMEOUT_MINUTES} minutes (all $($maxTimeoutRetries + 1) attempts exhausted)"
                    return 4
                }
            }
        }
    } finally {
        Pop-Location
    }
}

# Validate branch against prd.json
function Test-BranchMatch {
    param([string]$ProjectDir)
    $prdFile = Join-Path $ProjectDir 'prd.json'

    $currentBranch = ''
    try { $currentBranch = (& git branch --show-current 2>$null).Trim() } catch {}

    if (-not $currentBranch) {
        Write-Log 'WARN' 'Not in a git repository or detached HEAD'
        return
    }

    $expectedBranch = Get-BranchName -PrdFile $prdFile
    if (-not $expectedBranch) {
        Write-Log 'WARN' 'No branchName specified in prd.json - skipping branch validation'
        return
    }

    if ($currentBranch -ne $expectedBranch) {
        Write-Host ''
        Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
        Write-Log 'ERROR' '  BRANCH MISMATCH DETECTED'
        Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
        Write-Log 'ERROR' ''
        Write-Log 'ERROR' "  Current branch:   $currentBranch"
        Write-Log 'ERROR' "  Expected branch:  $expectedBranch"
        Write-Log 'ERROR' ''
        Write-Log 'ERROR' "  Please switch to the correct branch:"
        Write-Log 'ERROR' "    git checkout $expectedBranch"
        Write-Log 'ERROR' ''
        Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
        exit 1
    }
}

# Confirm branch before starting
function Confirm-Branch {
    param([string]$ProjectDir)
    $prdFile = Join-Path $ProjectDir 'prd.json'

    $currentBranch = ''
    try { $currentBranch = (& git branch --show-current 2>$null).Trim() } catch {}

    if (-not $currentBranch) {
        Write-Log 'WARN' 'Not in a git repository or detached HEAD'
        return
    }

    $expectedBranch = Get-BranchName -PrdFile $prdFile

    Write-Host ''
    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host "  Branch: $currentBranch"
    if ($expectedBranch) {
        Write-Host '  WARNING: You can ONLY push to this branch!'
        Write-Host '  Switching branches during execution is FORBIDDEN.'
    }
    Write-Host ([string]::new([char]0x2550, 55))

    if ($env:RALPH_NON_INTERACTIVE -eq '1') {
        Write-Log 'INFO' 'Non-interactive mode: auto-confirming branch'
        return
    }

    $reply = Read-Host 'Continue? (y/n)'
    if ($reply -notmatch '^[Yy]$') {
        Write-Log 'INFO' 'Aborted by user'
        exit 0
    }
}

# Main loop
function Start-MainLoop {
    param([string]$Name)
    $projectDir = Join-Path $ScriptDir "projects\$Name"

    # Ensure logs directory exists
    New-Item -ItemType Directory -Force -Path (Join-Path $projectDir 'logs') | Out-Null

    $env:LOG_FILE = Join-Path $projectDir "logs\ralph_$((Get-Date).ToString('yyyyMMdd')).log"

    Write-Log 'SUCCESS' "Ralph starting for project: $Name"
    Write-Log 'INFO' "Max calls/hour: $MAX_CALLS_PER_HOUR | Timeout: ${CLAUDE_TIMEOUT_MINUTES}m"
    if ($MAX_ITERATIONS -gt 0) {
        Write-Log 'INFO' "Max iterations: $MAX_ITERATIONS"
    } else {
        Write-Log 'INFO' 'Max iterations: unlimited'
    }
    Write-Log 'INFO' "Complete token: $COMPLETE_TOKEN"

    # Validate and confirm branch
    Test-BranchMatch -ProjectDir $projectDir
    Confirm-Branch -ProjectDir $projectDir

    # Show initial status
    $prdFile  = Join-Path $projectDir 'prd.json'
    $total    = Get-TotalStoryCount -PrdFile $prdFile
    $complete = Get-CompleteStoryCount -PrdFile $prdFile
    Write-Log 'INFO' "Stories: $complete/$total complete"

    # Initialize
    Initialize-RateLimiting -ProjectDir $projectDir
    Initialize-CircuitBreaker -ProjectDir $projectDir

    $loopCount = 0

    while ($true) {
        $loopCount++

        if ($MAX_ITERATIONS -gt 0) {
            Write-Log 'LOOP' "Loop #$loopCount / $MAX_ITERATIONS"
        } else {
            Write-Log 'LOOP' "Loop #$loopCount"
        }

        # Check max iterations
        if ($MAX_ITERATIONS -gt 0 -and $loopCount -gt $MAX_ITERATIONS) {
            Write-Log 'WARN' "Max iterations reached ($MAX_ITERATIONS)"
            Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'max_iterations'
            break
        }

        # Check circuit breaker
        if (Test-ShouldHaltExecution -ProjectDir $projectDir) {
            Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
            Write-Log 'ERROR' '  CIRCUIT BREAKER OPEN - EXECUTION HALTED'
            Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
            Write-Log 'ERROR' ''
            Write-Log 'ERROR' '  The circuit breaker tripped due to repeated failures'
            Write-Log 'ERROR' '  or lack of progress.'
            Write-Log 'ERROR' ''
            Write-Log 'ERROR' "  To reset and continue:"
            Write-Log 'ERROR' "    .\ralph\start.ps1 $Name -Reset"
            Write-Log 'ERROR' ''
            Write-Log 'ERROR' ([string]::new([char]0x2550, 55))
            Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'halted'
            break
        }

        # Check rate limit
        if (-not (Test-CanMakeCall -ProjectDir $projectDir)) {
            Wait-ForRateReset -ProjectDir $projectDir
            continue
        }

        # Check if all stories are complete BEFORE running agent
        $incompleteCount = Get-IncompleteStoryCount -PrdFile $prdFile
        if ($incompleteCount -eq 0) {
            Write-Log 'SUCCESS' 'All stories completed!'
            Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'complete'
            $totalStories = Get-TotalStoryCount -PrdFile $prdFile
            Write-Log 'INFO' "Completed $totalStories stories in $loopCount loops"
            break
        }

        Write-Log 'INFO' "Incomplete stories: $incompleteCount"
        Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'running'

        # Increment call counter
        $callsVal = Step-CallCounter -ProjectDir $projectDir
        Write-Log 'INFO' "API call $callsVal/$MAX_CALLS_PER_HOUR this hour"

        # Execute agent
        $execResult = 0
        try {
            $execResult = Invoke-Agent -ProjectDir $projectDir -LoopCount $loopCount
        } catch {
            $execResult = 1
            Write-Log 'ERROR' "Agent execution threw exception: $_"
        }

        switch ($execResult) {
            0 {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'success'
                Write-Log 'INFO' 'Pausing 5s before next loop...'
                Start-Sleep -Seconds 5
            }
            2 {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'complete'
                Write-Log 'SUCCESS' 'Project marked as COMPLETE!'
                $loopCount = $MAX_ITERATIONS + 1  # force loop exit
                break
            }
            5 {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'usage_limit'
                $latestLog = Get-ChildItem (Join-Path $projectDir 'logs\agent_*.log') -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($latestLog) {
                    Wait-ForUsageReset -OutputFile $latestLog.FullName
                } else {
                    Write-Log 'WARN' 'Could not find log file, waiting 1 hour...'
                    Start-Sleep -Seconds 3600
                }
                Write-Log 'SUCCESS' 'Limit reset! Resuming execution...'
            }
            3 {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'api_limit'
                Write-Log 'ERROR' 'API limit reached. Waiting 60 minutes...'
                $waitSec = 3600
                while ($waitSec -gt 0) {
                    Write-Host "`rTime until retry: $(Format-Duration $waitSec)   " -NoNewline -ForegroundColor Yellow
                    Start-Sleep -Seconds 10
                    $waitSec -= 10
                }
                Write-Host ''
            }
            4 {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'timeout'
                Write-Log 'WARN' 'All timeout retries exhausted, waiting 60s before next loop...'
                Start-Sleep -Seconds 60
            }
            default {
                Update-ProjectStatus -ProjectDir $projectDir -LoopCount $loopCount -StatusValue 'error'
                Write-Log 'WARN' 'Execution failed, waiting 30s before retry...'
                Start-Sleep -Seconds 30
            }
        }

        Write-Log 'LOOP' ([string]::new([char]0x2550, 55))
        Write-Log 'LOOP' "  End Loop #$loopCount"
        Write-Log 'LOOP' ([string]::new([char]0x2550, 55))
        Write-Host ''
    }

    Write-Log 'INFO' 'Ralph loop finished'
}

# Show project status
function Show-ProjectStatus {
    param([string]$Name)
    $projectDir = Join-Path $ScriptDir "projects\$Name"
    $statusFile = Join-Path $projectDir 'status.json'
    $prdFile    = Join-Path $projectDir 'prd.json'

    if (-not (Test-Path $statusFile)) {
        Write-Log 'ERROR' 'No status file found'
        exit 1
    }

    $data = Get-Content -Raw $statusFile | ConvertFrom-Json

    Write-Host ''
    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host "  Project: $Name"
    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host ''
    Write-Host "  Status:          $($data.status)"
    Write-Host "  Loop count:      $($data.loop_count)"
    Write-Host "  Current story:   $($data.current_story)"
    Write-Host "  Progress:        $($data.stories_complete)/$($data.stories_total) stories"
    Write-Host "  Calls this hour: $($data.calls_this_hour)/$($data.max_calls_per_hour)"
    Write-Host "  Last updated:    $($data.timestamp)"
    Write-Host ''

    # Show incomplete stories
    Write-Host ([string]::new([char]0x2500, 55))
    Write-Host '  Pending Stories'
    Write-Host ([string]::new([char]0x2500, 55))
    if (Test-Path $prdFile) {
        $prdData = $null
        try { $prdData = Get-Content -Raw $prdFile | ConvertFrom-Json } catch {}
        $stories = @()
        if ($prdData) {
            $stories = if ($prdData.userStories) { @($prdData.userStories) } else { @($prdData) }
        }
        $pendingStories = $stories | Where-Object { $_.passes -eq $false } |
            Sort-Object { if ($_.priority) { [int]$_.priority } else { 999 } } |
            Select-Object -First 5
        if ($pendingStories) {
            foreach ($s in $pendingStories) {
                $p = if ($s.priority) { $s.priority } else { '?' }
                $storyText = if ($s.story.Length -gt 45) { $s.story.Substring(0, 45) } else { $s.story }
                Write-Host "  o [$($s.id)] P$p $storyText"
            }
        } else {
            Write-Host '  (none)'
        }
    } else {
        Write-Host '  (none)'
    }
    Write-Host ''

    # Show circuit breaker status
    Show-CircuitStatus -ProjectDir $projectDir
}

# ═══════════════════════════════════════════════════════════
# MAIN ENTRY POINT
# ═══════════════════════════════════════════════════════════

if ($Help -or $ProjectName -eq '-h' -or $ProjectName -eq '--help') {
    Show-Help
    exit 0
}

if (-not $ProjectName) {
    Write-Log 'ERROR' 'Project name is required'
    Show-Help
    exit 1
}

$ProjectDir = Join-Path $ScriptDir "projects\$ProjectName"

if (-not (Test-Path $ProjectDir)) {
    Write-Log 'ERROR' "Project '$ProjectName' does not exist"
    Write-Log 'INFO' "Create it first with: .\ralph\new.ps1 $ProjectName"
    exit 1
}

# Check dependencies
if (-not (Test-Dependencies)) { exit 1 }

# Execute action
if ($Status) {
    Show-ProjectStatus -Name $ProjectName
} elseif ($Reset) {
    Reset-CircuitBreaker -ProjectDir $ProjectDir -Reason 'Manual reset via CLI'
} else {
    Start-MainLoop -Name $ProjectName
}
