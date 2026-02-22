# Ralph - Autonomous AI Development Loop

Ralph is an autonomous development loop system that uses **Cursor Agent** to iteratively implement features from a PRD (Product Requirements Document).

## Key Features

- ✅ **Cursor Agent Support** - Use Cursor's powerful AI agent for autonomous development
- ✅ **PowerShell Native** - Runs natively on Windows via PowerShell
- ✅ **Zero Configuration** - Works out of the box with Cursor Agent
- ✅ **Full Feature Parity** - All original Ralph features included

## Quick Start

To add Ralph to your existing project, copy the entire `ralph` directory into your repo:

```powershell
Copy-Item -Recurse path\to\ralph your-project\
```

Or if you are starting from this repo, clone and copy:

```powershell
git clone https://github.com/danielsinewe/ralph-cursor.git
Copy-Item -Recurse ralph-cursor your-project\ralph
```

```powershell
# 1. Create a new project
.\ralph\new.ps1 my-feature

# 2. Edit your PRD
code ralph\projects\my-feature\prd.md

# 3. Convert PRD to JSON tasks
.\ralph\convert.ps1 my-feature

# 4. Start the loop
.\ralph\start.ps1 my-feature
```

## Prerequisites

```powershell
# Install jq (JSON processor)
winget install jqlang.jq   # or: scoop install jq

# Cursor Agent - NO INSTALL NEEDED!
# Cursor Agent comes built-in with Cursor IDE
# Just ensure 'agent' is in your PATH
#
# Verify installation:
# agent --help
```

## Configuration

Ralph uses **Cursor Agent** (`agent --print --force`). The agent command is configured in `start.ps1` and `convert.ps1`.

## Commands

### `.\ralph\new.ps1 <project-name>`
Create a new project from template.

```powershell
.\ralph\new.ps1 signals
# Creates: ralph\projects\signals\
```

### `.\ralph\convert.ps1 <project-name>`
Convert your PRD.md to actionable JSON tasks using Cursor Agent.

```powershell
.\ralph\convert.ps1 signals
# Reads: ralph\projects\signals\prd.md
# Creates: ralph\projects\signals\prd.json
```

### `.\ralph\start.ps1 <project-name> [options]`
Run the autonomous development loop.

```powershell
# Run until complete
.\ralph\start.ps1 signals

# Run max 5 iterations
.\ralph\start.ps1 signals -MaxIterations 5

# Check status
.\ralph\start.ps1 signals -Status

# Reset circuit breaker if stuck
.\ralph\start.ps1 signals -Reset
```

Options:
- `-MaxIterations N` / `-n N` - Max loop iterations (default: 0 = unlimited)
- `-Calls NUM` / `-c NUM` - Max calls per hour (default: 100)
- `-Timeout MIN` / `-t MIN` - Agent timeout in minutes (default: 20)
- `-Status` / `-s` - Show project status and exit
- `-Reset` / `-r` - Reset circuit breaker

### `.\ralph\monitor.ps1 <project-name>`
Live status dashboard.

```powershell
.\ralph\monitor.ps1 signals
```

## Workflow

```mermaid
flowchart TD
    A["1. Write PRD (prd.md)<br/>Human-readable requirements document"] --> B["2. Convert to JSON (prd.json)<br/>Cursor Agent breaks down PRD into tasks"]
    B --> C{"3. Ralph Loop"}
    C --> D[Pick next story where passes=false]
    D --> E[Generate prompt with story + context]
    E --> F[Run Cursor Agent]
    F --> G[Analyze response - check status block]
    G --> H{Story complete?}
    H -- Yes --> I["Mark passes=true, commit"]
    I --> J{All stories done?}
    J -- Yes --> K[Exit]
    J -- No --> D
    H -- No --> D
```

## PRD JSON Format

The `prd.json` file has this structure:

```json
{
  "branchName": "ralph/feature-name",
  "userStories": [
    {
      "id": "1.1",
      "category": "functional",
      "story": "Short description of what to build",
      "steps": [
        "Step 1: What to do",
        "Step 2: Next action",
        "Step 3: How to verify"
      ],
      "acceptance": "Detailed acceptance criteria",
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}
```

### Fields

| Field | Description |
|-------|-------------|
| `branchName` | Git branch Ralph will create/use for this feature |
| `id` | Story identifier (phase.sequence, e.g., "1.1", "2.3") |
| `category` | One of: `technical`, `functional`, `ui` |
| `story` | One-sentence description of what to build |
| `steps` | Actionable steps to complete the story |
| `acceptance` | Definition of "done" |
| `priority` | **Lower = do first** (1-10 MVP, 11-20 Phase 2, 21+ Phase 3) |
| `passes` | Set to `true` when story is complete |
| `notes` | Ralph fills this with learnings during implementation |

## Safety Features

```mermaid
flowchart LR
    A[Agent Call] --> B{Rate Limit<br/>100 calls/hr}
    B -- OK --> C{Circuit Breaker}
    C -- CLOSED --> D[Run Agent]
    D --> E{Exit Detection}
    E -- "COMPLETE signal" --> F[Stop Loop]
    E -- Continue --> A
    C -- OPEN --> G[Halt - repeated failures]
    B -- Exceeded --> H[Wait for next hour]
    H --> A
```

- **Rate Limiting**: Max 100 calls/hour (configurable)
- **Circuit Breaker**: Auto-stops after repeated failures
- **Exit Detection**: Stops when Agent signals completion
- **Branch Isolation**: Each feature runs on its own git branch

## Learnings System

Ralph has a two-tier learning system:

```mermaid
flowchart TD
    A[Ralph Loop Iteration] --> B[Discovers patterns & learnings]
    B --> C{Type of learning?}
    C -- "Session-specific" --> D["progress.txt<br/><i>Per-project session memory</i>"]
    C -- "Reusable pattern" --> E["AGENTS.md<br/><i>Permanent docs for humans<br/>& future agents</i>"]
    D --> F[Next iteration reads progress.txt]
    E --> G[Future agents & humans benefit]
```

| File | Purpose | Lifetime |
|------|---------|----------|
| `progress.txt` | Session memory for Ralph | Per-project |
| `AGENTS.md` | Permanent docs for humans & future agents | Forever |

### progress.txt Structure

```markdown
## Codebase Patterns
- Migrations: Use IF NOT EXISTS
- Types: Export from actions.ts

## Key Files
- db/schema.ts
- app/auth/actions.ts
---
## 2024-01-15 - Story 1.1
- What was implemented
- **Learnings:** patterns discovered
```

### AGENTS.md Updates

Ralph updates `AGENTS.md` files in directories where it made changes:

✅ **Good additions:**
- "When modifying X, also update Y"
- "This module uses pattern Z"
- "Tests require dev server running"

❌ **Don't add:**
- Story-specific details
- Temporary notes

## Project Structure

```
ralph/
├── new.sh          # Create new project
├── convert.sh      # PRD → JSON converter
├── start.sh        # Main loop
├── monitor.sh      # Status dashboard
├── lib/
│   ├── utils.sh
│   ├── circuit_breaker.sh
│   └── response_analyzer.sh
├── templates/
│   ├── PROMPT.md        # Standard prompt
│   ├── prd-template.md  # PRD template
│   └── prd-schema.json  # JSON example
└── projects/
    └── <your-projects>/
        ├── prd.md         # Your PRD
        ├── prd.json       # Generated tasks
        ├── progress.txt   # Progress log
        ├── status.json    # Current status
        ├── PROMPT.md      # Standard prompt
        └── logs/          # Execution logs
```

## Troubleshooting

### Circuit breaker opened
```powershell
.\ralph\start.ps1 <project> -Status   # Check what happened
.\ralph\start.ps1 <project> -Reset    # Reset and continue
```

### Rate limit hit
Ralph automatically waits for the next hour.

### Agent not responding
Check the logs in `ralph\projects\<project>\logs\` for details.

