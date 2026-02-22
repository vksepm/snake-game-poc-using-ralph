# Running Cursor Agent in a Loop

A guide to building an autonomous AI development loop using Cursor Agent CLI.

---

## What This Is

A PowerShell script system that runs Cursor Agent repeatedly until a task is complete. It reads a list of tasks (PRD), picks the next incomplete one, runs the agent, and loops until everything is done.

```mermaid
flowchart TD
    A[1. Read task list] --> B[2. Pick next incomplete]
    B --> C[3. Run Cursor Agent]
    C --> D[4. Check if done]
    D -- Not done --> A
    D -- Done --> E[Exit]
```

---

## Prerequisites

```powershell
# Install jq
winget install jqlang.jq   # or: scoop install jq

# Cursor Agent comes built-in with Cursor IDE
# Verify:
agent --help
```

---
## Architecture Layers

Ralph is built in layers, each adding a safety mechanism:

```mermaid
flowchart BT
    L1["Layer 1: Task List<br/><i>Track tasks in prd.json</i>"]
    L2["Layer 2: Timeout<br/><i>Kill hung agents</i>"]
    L3["Layer 3: Completion Token<br/><i>Agent signals &lt;COMPLETE&gt;</i>"]
    L4["Layer 4: Circuit Breaker<br/><i>Detect stuck loops</i>"]
    L5["Layer 5: Prompt Engineering<br/><i>Context-rich prompts</i>"]
    L6["Layer 6: PRD<br/><i>Structured task definitions</i>"]
    L0["Core: while loop + Cursor Agent"]

    L0 --> L1 --> L2 --> L3 --> L4 --> L5 --> L6
```

## Ralph loop is just a loop

At its core, Ralph is a `while` loop that runs Cursor Agent repeatedly until a task is complete.

```powershell
while ($true) {
    $response = "Continue working on the feature. Say DONE when finished." | & cmd /c "agent --print --force" 2>&1

    Write-Host $response

    if ($response -match 'DONE') {
        Write-Host "Agent says it's done!"
        break
    }

    Start-Sleep -Seconds 2
}
```

This works. But it has problems: no timeout if the agent hangs, no rate limiting, no way to detect if the agent is stuck. The following layers add these safeguards one at a time.

---

## Layer 1: Add a Task List

Instead of checking for "DONE", let's track tasks in a JSON file. Add a `prd.json` with user stories.

```powershell
$ErrorActionPreference = 'Stop'

while ($true) {
    Write-Host "Running Agent..."

    "Implement the next task from prd.json" | & cmd /c "agent --print --force" | Set-Content output.log

    $incomplete = Get-Content -Raw prd.json | jq '[.userStories[] | select(.passes == false)] | length'

    if ([int]$incomplete -eq 0) {
        Write-Host "All done!"
        break
    }

    Write-Host "$incomplete tasks remaining..."
    Start-Sleep -Seconds 5
}
```

The `prd.json` file tracks each task:

```json
{
  "userStories": [
    {
      "story": "Add LumaUser interface and getSelf() method to LumaClient",
      "steps": [
        "Open packages/configs/src/luma/client.ts",
        "Add LumaUser interface with api_id, name, email fields",
        "Implement getSelf() method that calls GET /user/get-self endpoint"
      ],
      "acceptance": "getSelf() returns user info with valid API key",
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}
```

- `--force`: Allows shell commands (npm, git, etc.) required by Ralph.
- `jq`: Parses the JSON to count incomplete tasks. The loop exits when all stories have `passes: true`.

---

## Layer 2: Add Timeout

The agent can hang. Add a timeout using PowerShell jobs.

```powershell
$ErrorActionPreference = 'Stop'
$TIMEOUT_MINUTES = 15

while ($true) {
    Write-Host "Running Agent (timeout: ${TIMEOUT_MINUTES}m)..."

    $job = Start-Job -ScriptBlock {
        param($prompt)
        $prompt | & cmd /c "agent --print --force" 2>&1
    } -ArgumentList "Implement next task"

    $finished = $job | Wait-Job -Timeout ($TIMEOUT_MINUTES * 60)

    if ($finished) {
        $output = Receive-Job $job
        Remove-Job $job -Force
        $output | Set-Content output.log
        Write-Host "Agent finished"
    } else {
        Stop-Job $job
        Remove-Job $job -Force
        Write-Host "Agent timed out, retrying..."
        continue
    }

    $incomplete = Get-Content -Raw prd.json | jq '[.userStories[] | select(.passes == false)] | length'
    if ([int]$incomplete -eq 0) { break }

    Start-Sleep -Seconds 5
}
```

---

## Layer 3: Add Completion Token

The agent can signal it's done by outputting a special token.

```powershell
$COMPLETE_TOKEN = '<COMPLETE>'

# After running agent...
$content = Get-Content -Raw output.log
if ($content -match [regex]::Escape($COMPLETE_TOKEN)) {
    Write-Host "Agent signaled completion!"
    break
}
```

Now there are two exit conditions:
1. Agent outputs `<COMPLETE>` - it decided it's done
2. All tasks in `prd.json` have `passes: true` - fallback check

---

## Layer 4: Add Circuit Breaker

Detect when the agent is stuck (no progress, same error repeating).

```powershell
$NO_PROGRESS_COUNT = 0
$MAX_NO_PROGRESS = 3

function Save-Result {
    param([int]$FilesChanged)
    if ($FilesChanged -eq 0) {
        $script:NO_PROGRESS_COUNT++
    } else {
        $script:NO_PROGRESS_COUNT = 0
    }

    if ($NO_PROGRESS_COUNT -ge $MAX_NO_PROGRESS) {
        Write-Host "HALTED: No file changes in $NO_PROGRESS_COUNT loops"
        exit 1
    }
}

# After each agent run
$filesModified = (& git diff --name-only | Measure-Object -Line).Lines
Save-Result -FilesChanged $filesModified
```

Full circuit breaker tracks:
- Consecutive loops with no file changes
- Same error repeating multiple times
- Output length declining (possible stagnation)

---

## Layer 2 (continued): Timeout

(Covered above in Layer 2)

---

## Layer 5: The Prompt

The agent needs context. Generate a prompt with:

```powershell
function New-Prompt {
    @"
# Instructions

1. Read prd.json for tasks (stories with passes: false need work)
2. Pick the highest priority incomplete task
3. Implement it
4. Run tests
5. Commit: git commit -m "feat: [ID] - [Title]"
6. Update prd.json: set passes: true for completed story

## Task List

$(Get-Content -Raw prd.json)

## Progress So Far

$(Get-Content -Raw progress.txt)

Now implement the next incomplete story.
"@
}

# Use it
New-Prompt | & cmd /c "agent --print --force"
```

---

## Layer 6: The PRD (Product Requirements Document)

The task list. Structure:

```json
{
  "branchName": "ralph/my-feature",
  "userStories": [
    {
      "id": "1.1",
      "category": "technical",
      "story": "Create database schema for users",
      "steps": [
        "Create migration file",
        "Define users table with id, email, name",
        "Run migration"
      ],
      "acceptance": "Migration runs without error. Table exists in database.",
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}
```

Fields:
- `id`: "phase.sequence" (1.1, 1.2, 2.1...)
- `category`: technical | functional | ui
- `story`: One sentence, starts with verb
- `steps`: 3-7 actionable steps
- `acceptance`: Definition of "done"
- `priority`: Lower = do first
- `passes`: false until done
- `notes`: Claude fills with learnings

---

## Creating the PRD

### Step 1: Write a Loose Description

Start with a markdown file describing what you want:

```markdown
# Feature: User Subscriptions

I want users to be able to subscribe to plans.
There should be free, pro, and enterprise tiers.
Users can upgrade/downgrade.
Show usage limits based on plan.
```

### Step 2: Have AI Interview You

Ask Claude to interview you about the feature:

```
I want to build [feature]. Ask me clarifying questions
until you understand exactly what I need. Ask one
question at a time.
```

Questions it might ask:
- What payment provider? (Stripe, etc.)
- What happens when limit exceeded?
- Can users switch plans mid-cycle?
- What's the billing cycle?

### Step 3: Convert to PRD

After the interview, ask Claude to write a PRD:

```
Based on our conversation, write a detailed PRD
following this template: [paste prd-template.md]
```

### Step 4: Convert PRD to JSON

Use Cursor Agent to convert the markdown PRD to structured JSON:

```powershell
# Read the PRD
$prdContent = Get-Content -Raw prd.md

$prompt = @"
Convert this PRD to JSON with this structure:

{
  "branchName": "ralph/feature-name",
  "userStories": [
    {
      "id": "1.1",
      "category": "technical|functional|ui",
      "story": "One sentence task",
      "steps": ["Step 1", "Step 2"],
      "acceptance": "Definition of done",
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}

Rules:
- Break into small tasks (30-60 min each)
- Priority 1-10 for MVP, 11-20 for Phase 2
- Lower priority = do first
- Separate DB, API, UI into different stories

PRD:
$prdContent

Output only valid JSON, no explanation.
"@

$prompt | & cmd /c "agent --print" | Set-Content prd.json
```

---

## Full Script Structure

```
ralph/
├── start.sh           # Main loop
├── convert.sh         # PRD → JSON
├── new.sh             # Create new project
├── monitor.sh         # Status dashboard
├── lib/
│   ├── utils.sh       # Colors, logging, helpers
│   ├── circuit_breaker.sh
│   └── response_analyzer.sh
├── templates/
│   ├── PROMPT.md      # Prompt template
│   └── prd-template.md
└── projects/
    └── my-feature/
        ├── prd.md
        ├── prd.json
        ├── progress.txt
        └── logs/
```

---

## Running It

```powershell
# 1. Create project
.\ralph\new.ps1 my-feature

# 2. Write your PRD
code ralph\projects\my-feature\prd.md

# 3. Convert to JSON
.\ralph\convert.ps1 my-feature

# 4. Run the loop
.\ralph\start.ps1 my-feature
```

---

## Stopping Conditions

The loop stops when:

```mermaid
flowchart TD
    A[Loop Running] --> B{Check stop conditions}
    B --> C{"All stories pass?<br/>passes=true for all"}
    C -- Yes --> Z[Stop]
    B --> D{"Complete token?<br/>Agent outputs &lt;COMPLETE&gt;"}
    D -- Yes --> Z
    B --> E{"Circuit breaker open?<br/>No progress for 3 loops"}
    E -- Yes --> Z
    B --> F{"Rate limit?"}
    F -- Yes --> G[Wait for next hour]
    G --> A
    B --> H{"Max iterations reached?"}
    H -- Yes --> Z
    C -- No --> A
    D -- No --> A
    E -- No --> A
    H -- No --> A
```

1. **All stories pass**: `passes: true` for all items
2. **Complete token**: Agent outputs `<promise>COMPLETE</promise>`
3. **Circuit breaker opens**: No progress for 3 loops, or same error 5 times
4. **Rate limit**: Waits for next hour, then continues
5. **Max iterations**: If `-MaxIterations 10` flag set

---

## Key Files

### utils.ps1

```powershell
# Logging
function Write-Log {
    param([string]$Level, [string]$Message)
    $color = switch ($Level) {
        'INFO' { 'Blue' }; 'ERROR' { 'Red' }; 'SUCCESS' { 'Green' }
        default { 'White' }
    }
    Write-Host "[$Level] $Message" -ForegroundColor $color
}

# Count stories
function Get-IncompleteStoryCount {
    param([string]$PrdFile)
    Get-Content -Raw $PrdFile | jq '[.userStories[] | select(.passes == false)] | length'
}
```

### circuit_breaker.ps1

```powershell
# States: CLOSED (normal), HALF_OPEN (testing), OPEN (halted)

function Initialize-CircuitBreaker {
    '{"state": "CLOSED", "no_progress_count": 0}' | Set-Content .circuit_breaker.json
}

function Test-ShouldHaltExecution {
    $data = Get-Content -Raw .circuit_breaker.json | ConvertFrom-Json
    return $data.state -eq 'OPEN'
}
```

---

## Tips

1. **Start small**: First PRD should be 5-10 stories max
2. **Clear acceptance criteria**: Claude needs to know when it's done
3. **Check the logs**: `ralph/projects/<name>/logs/`
4. **Reset if stuck**: `./ralph/start.sh <name> --reset`
5. **Priority matters**: Lower number = done first

---

## Troubleshooting

**Agent not responding**
```powershell
# Check logs
Get-Content ralph\projects\my-feature\logs\agent_*.log -Tail 50
```

**Circuit breaker opened**
```powershell
.\ralph\start.ps1 my-feature -Status   # See why
.\ralph\start.ps1 my-feature -Reset    # Reset
```

**Rate limit hit**
The script waits automatically.

---

## That's It

The core idea is simple:

```mermaid
flowchart LR
    A["1. Define tasks<br/>as JSON"] --> B["2. Loop: run Agent,<br/>check if done"]
    B --> C["3. Safety: timeout,<br/>rate limit, circuit breaker"]
    C --> D["4. Let it run"]
```

The PRD is the key. Good task breakdown = good results.
