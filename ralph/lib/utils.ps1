# Ralph Utils - Common utility functions
# Dot-sourced by other Ralph scripts

# Log function with timestamps and colors
function Write-Log {
    param(
        [string]$Level,
        [string]$Message
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $color = switch ($Level) {
        'INFO'    { 'Blue' }
        'WARN'    { 'Yellow' }
        'ERROR'   { 'Red' }
        'SUCCESS' { 'Green' }
        'LOOP'    { 'Magenta' }
        'DEBUG'   { 'Cyan' }
        default   { 'White' }
    }
    Write-Host "[$timestamp] [$Level] $Message" -ForegroundColor $color

    if ($env:LOG_FILE) {
        "[$timestamp] [$Level] $Message" | Out-File -FilePath $env:LOG_FILE -Append -Encoding utf8
    }
}

# Get ISO timestamp
function Get-IsoTimestamp {
    (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

# Get seconds until next hour (for rate limit reset)
function Get-SecondsUntilNextHour {
    $now = Get-Date
    $nextHour = $now.Date.AddHours($now.Hour + 1)
    [int]($nextHour - $now).TotalSeconds
}

# Format seconds as HH:MM:SS
function Format-Duration {
    param([int]$Seconds)
    $ts = [TimeSpan]::FromSeconds($Seconds)
    '{0:D2}:{1:D2}:{2:D2}' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds
}

# Check if a command exists
function Test-CommandExists {
    param([string]$Name)
    $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

# Read JSON value
function Get-JsonValue {
    param([string]$File, [string]$Path)
    if (-not (Test-Path $File)) { return $null }
    try {
        $data = Get-Content -Raw $File | ConvertFrom-Json
        # Support simple dot-path like '.branchName' or '.userStories[0].id'
        $cleanPath = $Path.TrimStart('.')
        $result = $data
        foreach ($segment in $cleanPath.Split('.')) {
            if (-not $segment) { continue }
            $result = $result.$segment
        }
        return $result
    } catch { return $null }
}

# Update JSON value
function Set-JsonValue {
    param([string]$File, [string]$Path, [string]$Value)
    $data = Get-Content -Raw $File | ConvertFrom-Json
    $cleanPath = $Path.TrimStart('.')
    # Parse the value
    $parsedValue = try { $Value | ConvertFrom-Json } catch { $Value }
    $segments = $cleanPath.Split('.')
    $target = $data
    for ($i = 0; $i -lt $segments.Count - 1; $i++) {
        $target = $target.($segments[$i])
    }
    $target.($segments[-1]) = $parsedValue
    $data | ConvertTo-Json -Depth 10 | Set-Content -Path $File -Encoding utf8
}

# Count incomplete stories in prd.json
function Get-IncompleteStoryCount {
    param([string]$PrdFile)
    if (-not (Test-Path $PrdFile)) { return 0 }
    try {
        $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
        $stories = if ($data.userStories) { @($data.userStories) } else { @($data) }
        return @($stories | Where-Object { $_.passes -eq $false }).Count
    } catch { return 0 }
}

# Count complete stories in prd.json
function Get-CompleteStoryCount {
    param([string]$PrdFile)
    if (-not (Test-Path $PrdFile)) { return 0 }
    try {
        $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
        $stories = if ($data.userStories) { @($data.userStories) } else { @($data) }
        return @($stories | Where-Object { $_.passes -eq $true }).Count
    } catch { return 0 }
}

# Count total stories in prd.json
function Get-TotalStoryCount {
    param([string]$PrdFile)
    if (-not (Test-Path $PrdFile)) { return 0 }
    try {
        $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
        $stories = if ($data.userStories) { @($data.userStories) } else { @($data) }
        return @($stories).Count
    } catch { return 0 }
}

# Get next incomplete story from prd.json
function Get-NextStory {
    param([string]$PrdFile)
    if (-not (Test-Path $PrdFile)) { return $null }
    try {
        $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
        $stories = if ($data.userStories) { @($data.userStories) } else { @($data) }
        $next = $stories | Where-Object { $_.passes -eq $false } |
            Sort-Object { if ($_.priority) { [int]$_.priority } else { 999 } }, id |
            Select-Object -First 1
        if ($next) { return ($next | ConvertTo-Json -Compress -Depth 5) }
        return $null
    } catch { return $null }
}

# Mark story as complete in prd.json
function Set-StoryComplete {
    param([string]$PrdFile, [string]$StoryId)
    $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
    if ($data.userStories) {
        foreach ($s in $data.userStories) {
            if ($s.id -eq $StoryId) { $s.passes = $true }
        }
    } else {
        foreach ($s in @($data)) {
            if ($s.id -eq $StoryId) { $s.passes = $true }
        }
    }
    $data | ConvertTo-Json -Depth 10 | Set-Content -Path $PrdFile -Encoding utf8
}

# Get branch name from prd.json
function Get-BranchName {
    param([string]$PrdFile)
    if (-not (Test-Path $PrdFile)) { return '' }
    try {
        $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
        if ($data.branchName) { return $data.branchName }
        return ''
    } catch { return '' }
}

# Update story notes in prd.json
function Update-StoryNotes {
    param([string]$PrdFile, [string]$StoryId, [string]$Notes)
    $data = Get-Content -Raw $PrdFile | ConvertFrom-Json
    if ($data.userStories) {
        foreach ($s in $data.userStories) {
            if ($s.id -eq $StoryId) { $s.notes = $Notes }
        }
    } else {
        foreach ($s in @($data)) {
            if ($s.id -eq $StoryId) { $s.notes = $Notes }
        }
    }
    $data | ConvertTo-Json -Depth 10 | Set-Content -Path $PrdFile -Encoding utf8
}

# Append to progress file
function Add-Progress {
    param([string]$ProgressFile, [string]$StoryId, [string]$Message)
    $dateStr = (Get-Date).ToString('yyyy-MM-dd')
    $entry = @"

---
## $dateStr - Story $StoryId

$Message

**Learnings:**
- (Add any patterns discovered)
- (Add any gotchas encountered)

**Gotchas:**
- (Things you've encountered)
"@
    $entry | Out-File -FilePath $ProgressFile -Append -Encoding utf8
}

# Parse reset time from usage limit message
function Get-UsageResetWaitSeconds {
    param([string]$OutputFile)
    if (-not (Test-Path $OutputFile)) { return $null }
    $content = Get-Content -Raw $OutputFile
    if ($content -match 'resets (\d{1,2})(am|pm)') {
        $hour = [int]$Matches[1]
        $ampm = $Matches[2]
        if ($ampm -eq 'pm' -and $hour -ne 12) { $hour += 12 }
        elseif ($ampm -eq 'am' -and $hour -eq 12) { $hour = 0 }

        $now = Get-Date
        $resetTime = $now.Date.AddHours($hour)
        if ($resetTime -le $now) { $resetTime = $resetTime.AddDays(1) }
        return [int]($resetTime - $now).TotalSeconds
    }
    return $null
}

# Wait for Claude usage limit to reset with countdown
function Wait-ForUsageReset {
    param([string]$OutputFile)
    $waitSeconds = Get-UsageResetWaitSeconds -OutputFile $OutputFile
    if (-not $waitSeconds -or $waitSeconds -le 0) {
        Write-Log 'WARN' "Could not parse reset time, defaulting to 1 hour wait"
        $waitSeconds = 3600
    }

    $resetInfo = ''
    $content = Get-Content -Raw $OutputFile
    if ($content -match '(resets \d{1,2}(?:am|pm) \([A-Za-z/_]+\))') {
        $resetInfo = $Matches[1]
    }

    $waitSeconds += 60  # buffer

    Write-Log 'WARN' "Usage limit reached"
    Write-Log 'INFO' "Reset time: $resetInfo"
    Write-Log 'INFO' "Waiting $(Format-Duration $waitSeconds) until reset (+60s buffer)..."

    while ($waitSeconds -gt 0) {
        $remaining = Format-Duration $waitSeconds
        Write-Host "`rTime until reset: $remaining   " -NoNewline -ForegroundColor Yellow
        Start-Sleep -Seconds 1
        $waitSeconds--
        if ($waitSeconds % 600 -eq 0 -and $waitSeconds -gt 0) {
            Write-Log 'INFO' "Still waiting... $remaining remaining"
        }
    }
    Write-Host ''
    Write-Log 'SUCCESS' "Reset time reached! Resuming..."
}

# Check if output indicates usage limit
function Test-UsageLimit {
    param([string]$OutputFile)
    if (-not (Test-Path $OutputFile)) { return $false }
    $content = Get-Content -Raw $OutputFile
    return ($content -match "out of extra usage|You're out of extra usage")
}

# Check dependencies
function Test-Dependencies {
    $missing = @()

    if (-not (Test-CommandExists 'agent')) {
        $missing += 'agent (Cursor CLI Agent - ensure it is in PATH)'
    }
    if (-not (Test-CommandExists 'jq')) {
        $missing += 'jq (JSON processor)'
    }

    if ($missing.Count -gt 0) {
        Write-Log 'ERROR' 'Missing dependencies:'
        foreach ($dep in $missing) {
            Write-Host "  - $dep"
        }
        Write-Host ''
        Write-Host 'Install with:'
        Write-Host '  winget install jqlang.jq   # or scoop install jq'
        Write-Host '  Ensure Cursor Agent (agent) is in your PATH'
        return $false
    }
    return $true
}
