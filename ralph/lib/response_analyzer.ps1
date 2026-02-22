# Ralph Response Analyzer - Analyzes Agent output
# Detects completion signals, errors, and progress

$script:ANALYSIS_FILE = '.last_analysis.json'

function Invoke-ResponseAnalysis {
    param(
        [string]$OutputFile,
        [string]$ProjectDir
    )
    $analysisFile = Join-Path $ProjectDir $script:ANALYSIS_FILE

    if (-not (Test-Path $OutputFile)) {
        Write-Log 'WARN' 'No output file to analyze'
        return 1
    }

    $outputContent = Get-Content -Raw $OutputFile
    $outputLength  = $outputContent.Length

    # Defaults
    $statusBlock     = ''
    $status          = ''
    $tasksCompleted  = 0
    $filesModified   = 0
    $testsStatus     = 'NOT_RUN'
    $workType        = 'UNKNOWN'
    $exitSignal      = 'false'
    $recommendation  = ''

    # Extract RALPH_STATUS block if present
    if ($outputContent -match '(?s)---RALPH_STATUS---(.*?)---END_RALPH_STATUS---') {
        $statusBlock = $Matches[1]
        if ($statusBlock -match 'STATUS:\s*(.+)') { $status = $Matches[1].Trim() }
        if ($statusBlock -match 'TASKS_COMPLETED_THIS_LOOP:\s*(\d+)') { $tasksCompleted = [int]$Matches[1] }
        if ($statusBlock -match 'FILES_MODIFIED:\s*(\d+)') { $filesModified = [int]$Matches[1] }
        if ($statusBlock -match 'TESTS_STATUS:\s*(.+)') { $testsStatus = $Matches[1].Trim() }
        if ($statusBlock -match 'WORK_TYPE:\s*(.+)') { $workType = $Matches[1].Trim() }
        if ($statusBlock -match 'EXIT_SIGNAL:\s*(.+)') { $exitSignal = $Matches[1].Trim() }
        if ($statusBlock -match 'RECOMMENDATION:\s*(.+)') { $recommendation = $Matches[1].Trim() }
    }

    # Detect completion signals in text
    $completionSignals = 0
    $completionPatterns = @(
        'all.*complete',
        'project.*complete',
        'nothing.*left.*to.*implement',
        'all.*tasks.*done',
        'implementation.*complete',
        'feature.*complete'
    )
    foreach ($pattern in $completionPatterns) {
        if ($outputContent -match $pattern) { $completionSignals++ }
    }

    # Detect errors (filter out JSON field patterns)
    $hasErrors    = 'false'
    $errorCount   = 0
    $errorMessage = ''

    $lines = $outputContent -split "`n"
    $errorPattern = '(^Error:|^ERROR:|^error:|\]: error|Error occurred|failed with error|[Ee]xception|Fatal|FATAL)'
    $jsonFieldPattern = '"[^"]*error[^"]*":'
    foreach ($line in $lines) {
        if ($line -match $jsonFieldPattern) { continue }
        if ($line -match $errorPattern) {
            $errorCount++
            if (-not $errorMessage) { $errorMessage = $line.Trim().Substring(0, [Math]::Min(200, $line.Trim().Length)) }
        }
    }
    if ($errorCount -gt 0) { $hasErrors = 'true' }

    # Detect test-only loop
    $isTestOnly = 'false'
    if ($workType -eq 'TESTING' -and $filesModified -eq 0) { $isTestOnly = 'true' }

    # Write analysis result
    $analysis = @{
        timestamp        = Get-IsoTimestamp
        output_length    = $outputLength
        has_status_block = [bool]$statusBlock
        status           = $status
        tasks_completed  = $tasksCompleted
        files_modified   = $filesModified
        tests_status     = $testsStatus
        work_type        = $workType
        exit_signal      = ($exitSignal -eq 'true')
        recommendation   = $recommendation
        completion_signals = $completionSignals
        has_errors       = ($hasErrors -eq 'true')
        error_count      = $errorCount
        error_message    = ($errorMessage -replace '"', '\"')
        is_test_only     = ($isTestOnly -eq 'true')
    }
    $analysis | ConvertTo-Json -Depth 5 | Set-Content -Path $analysisFile -Encoding utf8

    # Return appropriate exit code
    if ($exitSignal -eq 'true') { return 2 }
    elseif ($hasErrors -eq 'true') { return 1 }
    else { return 0 }
}

function Get-AnalysisResult {
    param(
        [string]$ProjectDir,
        [string]$Field
    )
    $analysisFile = Join-Path $ProjectDir $script:ANALYSIS_FILE
    if (Test-Path $analysisFile) {
        $data = Get-Content -Raw $analysisFile | ConvertFrom-Json
        return $data.$Field
    }
    return ''
}

function Test-ShouldExitGracefully {
    param([string]$ProjectDir)
    $analysisFile = Join-Path $ProjectDir $script:ANALYSIS_FILE
    if (-not (Test-Path $analysisFile)) { return $null }

    $data = Get-Content -Raw $analysisFile | ConvertFrom-Json

    if ($data.exit_signal -eq $true) { return 'exit_signal' }
    if ($data.completion_signals -ge 2) { return 'completion_signals' }

    return $null
}

function Write-AnalysisSummary {
    param([string]$ProjectDir)
    $analysisFile = Join-Path $ProjectDir $script:ANALYSIS_FILE
    if (-not (Test-Path $analysisFile)) { return }

    $data = Get-Content -Raw $analysisFile | ConvertFrom-Json
    Write-Log 'INFO' "Analysis: status=$($data.status), tasks=$($data.tasks_completed), files=$($data.files_modified), tests=$($data.tests_status), work=$($data.work_type), exit=$($data.exit_signal)"
}
