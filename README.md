# Snake Game (POC)

This minimal Snake game was built using the cursor agent CLI and the Ralph framework.

## About

Ralph is a loop-based, continuous-iteration paradigm for AI agents that treats agent logic as an event-driven, stateful loop. It emphasizes modular agents, reproducible iteration, and a developer-friendly cycle of observe → decide → act, enabling compact orchestration of agent behavior. For a concise overview, see the original article:

- From React to Ralph Loop — a continuous iteration paradigm for AI agents: https://www.alibabacloud.com/blog/from-react-to-ralph-loop-a-continuous-iteration-paradigm-for-ai-agents_602799

![Snake Game Demo](img/Building%20Snake%20Game%20with%20Ralph%20Loop%20AI.png)

## How this project was built

- Orchestration: The project was scaffolded and iterated using the cursor agent CLI to drive changes and coordinate local edits.
- Runtime / patterns: The code uses a simple canvas-based game loop, with state updated on fixed ticks and rendering driven by requestAnimationFrame.

## Run

Open `index.html` directly in a browser (no build tools required).

## Codebase

Refer to the repository for implementation details and agent scripts:

- [index.html](index.html#L1) — main game HTML/JS/CSS
- [AGENTS.md](AGENTS.md#L1) — project notes and agent patterns
- [ralph/](ralph/) — helper scripts, tools, and templates used while developing and iterating on the project

## Notes

- This is a proof-of-concept demonstrating how a small interactive app can be developed and iterated using the cursor agent CLI and Ralph's loop-oriented approach.
- For deeper context on Ralph and agent design decisions, consult the article linked above and the files in the `ralph/` folder.
