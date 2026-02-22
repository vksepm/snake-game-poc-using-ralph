# Ralph Convert - Convert PRD.md to prd.json and requirements.md using Cursor Agent
param(
    [Parameter(Position=0)]
    [string]$ProjectName,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot

. "$ScriptDir\lib\utils.ps1"

$AgentCmd = 'agent --print --force'



function Show-Help {
    @"
Ralph Convert - Convert PRD.md to JSON tasks and requirements

Usage: .\convert.ps1 <project-name>

Arguments:
    project-name    Name of the Ralph project to convert

Examples:
    .\convert.ps1 signals
    .\convert.ps1 pagination

This will run a two-phase conversion process:

Phase 1 - Initial Conversion:
  - Read ralph\projects\<project-name>\prd.md
  - Generate prd.json (actionable user stories)
  - Generate requirements.md (technical specifications)

Phase 2 - Verification:
  - Re-read the original PRD and generated files
  - Verify comprehensive coverage of all requirements
  - Add any missing stories or technical details
"@
}

function New-ConversionPrompt {
    param([string]$Name, [string]$Dir)
    @"
# PRD to Tasks Conversion

You are converting a PRD into actionable tasks. Read and edit the following files:

## Files to work with:
- READ: $Dir/prd.md (the source PRD)
- EDIT: $Dir/prd.json (write user stories here)
- EDIT: $Dir/requirements.md (write technical specs here)

## Instructions:

### 1. First, read the PRD file to understand the requirements.

### 2. Edit prd.json with this structure:
``````json
{
  "branchName": "ralph/$Name",
  "userStories": [
    {
      "id": "1.1",
      "category": "technical|functional|ui",
      "story": "Clear one-sentence description starting with action verb",
      "steps": ["Step 1", "Step 2", "Step 3"],
      "acceptance": "Testable criteria for completion",
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}
``````

Story guidelines:
- "technical" = Database, API, backend, types/schemas
- "functional" = Business logic, features
- "ui" = Frontend components, pages, styling
- Priority: 1-10 (lower = higher priority, implement first)
- Each story should be completable in 30-60 minutes
- Order by dependencies (infrastructure before features, backend before frontend)

### 3. Edit requirements.md with technical specifications:
- System architecture requirements
- Data models and structures
- API specifications
- User interface requirements
- Performance requirements
- Security considerations

### 4. After editing both files, output a brief summary of what was created.

Important Requirement: For both files, use simple, direct and informational language. Avoid being verbose where it's not necessary.

Now read the PRD and edit the files.
"@
}

function New-VerificationPrompt {
    param([string]$Dir)
    @"
# PRD to JSON Verification

You are verifying that a generated prd.json comprehensively covers all requirements from the original PRD.

## Files to work with:
- READ: $Dir/prd.md (the original PRD - source of truth)
- READ & EDIT: $Dir/prd.json (the generated user stories)
- READ & EDIT: $Dir/requirements.md (the generated technical specs)

## Instructions:

### 1. Carefully read the original PRD.md and understand ALL requirements, features, and details.

### 2. Read the generated prd.json and requirements.md.

### 3. Compare and verify:
- Does prd.json cover ALL features mentioned in the PRD?
- Are there any edge cases, error handling, or UX details in the PRD that are missing from the stories?
- Does requirements.md capture all technical specifications from the PRD?

### 4. If anything is missing or incomplete:
- ADD new user stories to cover missing features
- UPDATE existing stories if their scope is incomplete
- UPDATE requirements.md if technical details are missing
- Ensure all additions follow the same format and guidelines.
"@
}

function Start-ConvertMain {
    param([string]$Name)

    if (-not $Name) {
        Write-Log 'ERROR' 'Project name is required'
        Show-Help
        exit 1
    }

    $projectDir = Join-Path $ScriptDir "projects\$Name"
    $prdFile    = Join-Path $projectDir 'prd.md'
    $jsonFile   = Join-Path $projectDir 'prd.json'

    if (-not (Test-Path $projectDir)) {
        Write-Log 'ERROR' "Project '$Name' does not exist"
        Write-Log 'INFO' "Create it first with: .\ralph\new.ps1 $Name"
        exit 1
    }

    if (-not (Test-Path $prdFile)) {
        Write-Log 'ERROR' "PRD file not found: $prdFile"
        exit 1
    }

    # Check if prd.json already has stories
    if (Test-Path $jsonFile) {
        $existingCount = 0
        try {
            $existingData = Get-Content -Raw $jsonFile | ConvertFrom-Json
            if ($existingData.userStories) { $existingCount = @($existingData.userStories).Count }
        } catch {}
        if ($existingCount -gt 0) {
            Write-Log 'WARN' "prd.json already has $existingCount stories"
            $response = Read-Host 'Overwrite? [y/N]'
            if ($response -notmatch '^[Yy]$') {
                Write-Log 'INFO' 'Cancelled'
                exit 0
            }
        }
    }

    Write-Log 'INFO' "Converting PRD to tasks for project: $Name"
    Write-Log 'INFO' 'Agent will edit prd.json and requirements.md directly...'

    # Create log directory
    $timestamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
    New-Item -ItemType Directory -Force -Path (Join-Path $projectDir 'logs') | Out-Null

    # ═══════════════════════════════════════════════════════════
    # PHASE 1: Initial Conversion
    # ═══════════════════════════════════════════════════════════
    Write-Host ''
    Write-Log 'INFO' ([string]::new([char]0x2501, 55))
    Write-Log 'INFO' 'PHASE 1: Converting PRD to tasks'
    Write-Log 'INFO' ([string]::new([char]0x2501, 55))
    Write-Host ''

    $tempPrompt = [System.IO.Path]::GetTempFileName()
    # Use forward slashes in the prompt for the agent
    $projectDirForPrompt = $projectDir -replace '\\', '/'
    New-ConversionPrompt -Name $Name -Dir $projectDirForPrompt | Set-Content -Path $tempPrompt -Encoding utf8

    $convertLog = Join-Path $projectDir "logs\convert_${timestamp}.log"
    Write-Log 'INFO' "Log file: $convertLog"

    # Run agent - show spinner as a simple message since PS jobs are heavy
    Write-Host "  Running Agent (Phase 1: Initial conversion)..." -ForegroundColor Green -NoNewline

    $convertSuccess = $true
    try {
        $output = Get-Content -Raw $tempPrompt | & cmd /c "$AgentCmd" 2>&1
        $output | Set-Content -Path $convertLog -Encoding utf8
    } catch {
        $convertSuccess = $false
    }
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { $convertSuccess = $false }

    Write-Host "`r                                                           " -NoNewline
    Write-Host ''

    Remove-Item -Force $tempPrompt -ErrorAction SilentlyContinue

    if (-not $convertSuccess) {
        Write-Log 'ERROR' 'Agent conversion failed'
        Write-Log 'INFO' "Check log: $convertLog"
        exit 1
    }

    # Verify files were created
    $storyCount = 0
    if (Test-Path $jsonFile) {
        try {
            $phaseData = Get-Content -Raw $jsonFile | ConvertFrom-Json
            if ($phaseData.userStories) { $storyCount = @($phaseData.userStories).Count }
        } catch {}
    }

    if ($storyCount -eq 0) {
        Write-Log 'ERROR' 'prd.json has no stories - conversion failed'
        Write-Log 'INFO' "Check the log file: $convertLog"
        exit 1
    }

    Write-Log 'SUCCESS' "Phase 1 complete: Generated $storyCount stories"
    Write-Host ''

    # ═══════════════════════════════════════════════════════════
    # PHASE 2: Verification
    # ═══════════════════════════════════════════════════════════
    Write-Log 'INFO' ([string]::new([char]0x2501, 55))
    Write-Log 'INFO' 'PHASE 2: Verifying completeness against PRD'
    Write-Log 'INFO' ([string]::new([char]0x2501, 55))
    Write-Host ''

    # Save a copy of current stories for comparison
    $storiesBefore = [System.IO.Path]::GetTempFileName()
    Copy-Item $jsonFile $storiesBefore

    $verifyPrompt = [System.IO.Path]::GetTempFileName()
    New-VerificationPrompt -Dir $projectDirForPrompt | Set-Content -Path $verifyPrompt -Encoding utf8

    $verifyLog = Join-Path $projectDir "logs\verify_${timestamp}.log"
    Write-Log 'INFO' "Log file: $verifyLog"

    Write-Host "  Running Agent (Phase 2: Verification & gap analysis)..." -ForegroundColor Green -NoNewline

    $verifySuccess = $true
    try {
        $output = Get-Content -Raw $verifyPrompt | & cmd /c "$AgentCmd" 2>&1
        $output | Set-Content -Path $verifyLog -Encoding utf8
    } catch {
        $verifySuccess = $false
    }
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { $verifySuccess = $false }

    Write-Host "`r                                                              " -NoNewline
    Write-Host ''

    Remove-Item -Force $verifyPrompt -ErrorAction SilentlyContinue

    if (-not $verifySuccess) {
        Write-Log 'WARN' 'Verification phase failed - but initial conversion succeeded'
        Write-Log 'INFO' "Check log: $verifyLog"
    } else {
        # Compare before/after
        $finalStoryCount = 0
        $addedCount  = 0
        $editedCount = 0

        if (Test-Path $jsonFile) {
            try {
                $afterData = Get-Content -Raw $jsonFile | ConvertFrom-Json
                if ($afterData.userStories) { $finalStoryCount = @($afterData.userStories).Count }
            } catch {}

            try {
                $beforeData = Get-Content -Raw $storiesBefore | ConvertFrom-Json
                $idsBefore = @($beforeData.userStories | ForEach-Object { $_.id }) | Sort-Object
                $idsAfter  = @($afterData.userStories | ForEach-Object { $_.id }) | Sort-Object

                foreach ($id in $idsAfter) {
                    if ($id -and $idsBefore -notcontains $id) { $addedCount++ }
                }

                foreach ($id in $idsBefore) {
                    if ($id -and $idsAfter -contains $id) {
                        $bStory = $beforeData.userStories | Where-Object { $_.id -eq $id } | Select-Object -First 1
                        $aStory = $afterData.userStories | Where-Object { $_.id -eq $id } | Select-Object -First 1
                        $bCompare = $bStory | Select-Object -Property * -ExcludeProperty passes, notes | ConvertTo-Json -Compress -Depth 5
                        $aCompare = $aStory | Select-Object -Property * -ExcludeProperty passes, notes | ConvertTo-Json -Compress -Depth 5
                        if ($bCompare -ne $aCompare) { $editedCount++ }
                    }
                }
            } catch {}
        }

        $changes = ''
        if ($addedCount -gt 0)  { $changes = "Added $addedCount" }
        if ($editedCount -gt 0) {
            if ($changes) { $changes += ", Edited $editedCount" }
            else          { $changes = "Edited $editedCount" }
        }

        if ($changes) {
            Write-Log 'SUCCESS' "Phase 2 complete: $changes (total: $finalStoryCount)"
        } else {
            Write-Log 'SUCCESS' "Phase 2 complete: Verified all $finalStoryCount stories (no changes needed)"
        }
    }

    Remove-Item -Force $storiesBefore -ErrorAction SilentlyContinue
    Write-Host ''

    # ═══════════════════════════════════════════════════════════
    # SUMMARY
    # ═══════════════════════════════════════════════════════════
    $jsonData = $null
    $finalCount = 0
    try {
        $jsonData = Get-Content -Raw $jsonFile | ConvertFrom-Json
        if ($jsonData.userStories) { $finalCount = @($jsonData.userStories).Count }
    } catch {}

    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host '  CONVERSION COMPLETE'
    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host ''
    $branchName = if ($jsonData -and $jsonData.branchName) { $jsonData.branchName } else { 'not set' }
    Write-Host "Branch: $branchName"
    Write-Host "Total stories: $finalCount"
    Write-Host ''
    Write-Host 'Stories by category:'
    if ($jsonData -and $jsonData.userStories) {
        @($jsonData.userStories) | Group-Object -Property category | ForEach-Object {
            Write-Host "  $($_.Name): $($_.Count) stories"
        }
    }
    Write-Host ''
    Write-Host 'First 5 stories (by priority):'
    if ($jsonData -and $jsonData.userStories) {
        @($jsonData.userStories) | Sort-Object { [int]$_.priority } | Select-Object -First 5 | ForEach-Object {
            Write-Host "  [$($_.id)] P$($_.priority) ($($_.category)) $($_.story)"
        }
    }
    Write-Host ''
    Write-Host ([string]::new([char]0x2550, 55))
    Write-Host ''
    Write-Host 'Logs:'
    Write-Host "  - Conversion: $convertLog"
    Write-Host "  - Verification: $verifyLog"
    Write-Host ''
    Write-Host 'Next steps:'
    Write-Host "  1. Review: Get-Content $jsonFile | jq ."
    Write-Host "  2. Start:  .\ralph\start.ps1 $Name"
    Write-Host ''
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

Start-ConvertMain -Name $ProjectName
