# Ralph Circuit Breaker - Prevents runaway loops
# Detects stagnation, repeated errors, and auto-halts

# Circuit breaker states
$script:CB_STATE_CLOSED    = 'CLOSED'
$script:CB_STATE_HALF_OPEN = 'HALF_OPEN'
$script:CB_STATE_OPEN      = 'OPEN'

# Thresholds (configurable via env vars)
$script:CB_NO_PROGRESS_THRESHOLD  = if ($env:CB_NO_PROGRESS_THRESHOLD)  { [int]$env:CB_NO_PROGRESS_THRESHOLD }  else { 3 }
$script:CB_SAME_ERROR_THRESHOLD   = if ($env:CB_SAME_ERROR_THRESHOLD)   { [int]$env:CB_SAME_ERROR_THRESHOLD }   else { 5 }
$script:CB_OUTPUT_DECLINE_THRESHOLD = if ($env:CB_OUTPUT_DECLINE_THRESHOLD) { [int]$env:CB_OUTPUT_DECLINE_THRESHOLD } else { 70 }

$script:CB_STATE_FILE = '.circuit_breaker.json'

function Initialize-CircuitBreaker {
    param([string]$ProjectDir)
    $cbFile = Join-Path $ProjectDir $script:CB_STATE_FILE
    if (-not (Test-Path $cbFile)) {
        $init = @{
            state              = $script:CB_STATE_CLOSED
            no_progress_count  = 0
            same_error_count   = 0
            last_error         = ''
            last_files_changed = 0
            last_output_length = 0
            history            = @()
            opened_at          = $null
            opened_reason      = $null
        }
        $init | ConvertTo-Json -Depth 5 | Set-Content -Path $cbFile -Encoding utf8
    }
}

function Get-CircuitState {
    param([string]$ProjectDir)
    $cbFile = Join-Path $ProjectDir $script:CB_STATE_FILE
    if (Test-Path $cbFile) {
        $data = Get-Content -Raw $cbFile | ConvertFrom-Json
        return $data.state
    }
    return $script:CB_STATE_CLOSED
}

function Test-ShouldHaltExecution {
    param([string]$ProjectDir)
    return (Get-CircuitState -ProjectDir $ProjectDir) -eq $script:CB_STATE_OPEN
}

function Save-LoopResult {
    param(
        [string]$ProjectDir,
        [int]$LoopCount,
        [int]$FilesChanged,
        [string]$HasErrors,
        [int]$OutputLength,
        [string]$ErrorMessage = ''
    )

    $cbFile = Join-Path $ProjectDir $script:CB_STATE_FILE
    if (-not (Test-Path $cbFile)) {
        Initialize-CircuitBreaker -ProjectDir $ProjectDir
    }

    $data = Get-Content -Raw $cbFile | ConvertFrom-Json

    $noProgressCount  = [int]$data.no_progress_count
    $sameErrorCount   = [int]$data.same_error_count
    $lastError        = [string]$data.last_error
    $lastOutput       = [int]$data.last_output_length
    $currentState     = [string]$data.state
    $newState         = $currentState
    $openReason       = ''

    # Check for no progress
    if ($FilesChanged -eq 0) {
        $noProgressCount++
        if ($noProgressCount -ge $script:CB_NO_PROGRESS_THRESHOLD) {
            $newState   = $script:CB_STATE_OPEN
            $openReason = "No file changes in $noProgressCount consecutive loops"
        }
    } else {
        $noProgressCount = 0
    }

    # Check for repeated errors
    if ($HasErrors -eq 'true') {
        if ($ErrorMessage -eq $lastError -and $lastError -ne '') {
            $sameErrorCount++
            if ($sameErrorCount -ge $script:CB_SAME_ERROR_THRESHOLD) {
                $newState   = $script:CB_STATE_OPEN
                $openReason = "Same error repeated $sameErrorCount times"
            }
        } else {
            $sameErrorCount = 1
        }
    } else {
        $sameErrorCount = 0
        $ErrorMessage   = ''
    }

    # Check for output decline
    if ($lastOutput -gt 0 -and $OutputLength -gt 0) {
        $declinePercent = [int](($lastOutput - $OutputLength) * 100 / $lastOutput)
        if ($declinePercent -gt $script:CB_OUTPUT_DECLINE_THRESHOLD) {
            Write-Log 'WARN' "Output declined by ${declinePercent}% (possible stagnation)"
        }
    }

    $timestamp = Get-IsoTimestamp
    $historyEntry = @{
        loop          = $LoopCount
        timestamp     = $timestamp
        files_changed = $FilesChanged
        output_length = $OutputLength
    }

    # Keep last 10 history entries
    $history = @($data.history)
    $history += $historyEntry
    if ($history.Count -gt 10) { $history = $history[-10..-1] }

    $data.state              = $newState
    $data.no_progress_count  = $noProgressCount
    $data.same_error_count   = $sameErrorCount
    $data.last_error         = $ErrorMessage
    $data.last_files_changed = $FilesChanged
    $data.last_output_length = $OutputLength
    $data.history            = $history

    if ($newState -eq $script:CB_STATE_OPEN) {
        $data.opened_at     = $timestamp
        $data.opened_reason = $openReason
    }

    $data | ConvertTo-Json -Depth 5 | Set-Content -Path $cbFile -Encoding utf8

    if ($newState -eq $script:CB_STATE_OPEN -and $currentState -ne $script:CB_STATE_OPEN) {
        Write-Log 'ERROR' "Circuit breaker OPENED: $openReason"
        return $false
    }
    return $true
}

function Reset-CircuitBreaker {
    param(
        [string]$ProjectDir,
        [string]$Reason = 'Manual reset'
    )
    $cbFile = Join-Path $ProjectDir $script:CB_STATE_FILE
    if (Test-Path $cbFile) {
        $data = Get-Content -Raw $cbFile | ConvertFrom-Json
        $data.state             = 'CLOSED'
        $data.no_progress_count = 0
        $data.same_error_count  = 0
        $data.last_error        = ''
        $data.opened_at         = $null
        $data.opened_reason     = $null

        $resetEntry = @{
            event     = 'reset'
            reason    = $Reason
            timestamp = Get-IsoTimestamp
        }
        $history = @($data.history)
        $history += $resetEntry
        $data.history = $history

        $data | ConvertTo-Json -Depth 5 | Set-Content -Path $cbFile -Encoding utf8
        Write-Log 'SUCCESS' "Circuit breaker reset: $Reason"
    }
}

function Show-CircuitStatus {
    param([string]$ProjectDir)
    $cbFile = Join-Path $ProjectDir $script:CB_STATE_FILE
    if (-not (Test-Path $cbFile)) {
        Write-Host 'Circuit breaker not initialized'
        return
    }

    $data = Get-Content -Raw $cbFile | ConvertFrom-Json
    Write-Host 'Circuit Breaker Status'
    Write-Host '======================'
    Write-Host ''
    Write-Host "State:             $($data.state)"
    Write-Host "No Progress Count: $($data.no_progress_count)/$($script:CB_NO_PROGRESS_THRESHOLD)"
    Write-Host "Same Error Count:  $($data.same_error_count)/$($script:CB_SAME_ERROR_THRESHOLD)"
    if ($data.last_error) { Write-Host "Last Error:        $($data.last_error)" }
    if ($data.opened_at)  { Write-Host "Opened At:         $($data.opened_at)" }
    if ($data.opened_reason) { Write-Host "Opened Reason:     $($data.opened_reason)" }
}
