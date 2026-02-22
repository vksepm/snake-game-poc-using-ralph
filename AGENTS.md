# Snake Game

## Build / Run
- Open `index.html` directly in a browser. No build tools or dependencies required.
- All HTML, CSS, and JS live in a single `index.html` file.

## Patterns
- Canvas dimensions are calculated from viewport size: `cellSize = Math.floor(Math.min(innerWidth / GRID_COLS, innerHeight / GRID_ROWS))`
- `cellSize` is a module-level variable updated by `resizeCanvas()`; all rendering uses it for grid-to-pixel conversion
- Grid is 20x20 with a 150ms base tick interval (constants at top of script)
- Direction system uses two lookups: `DIRECTION_VECTORS` for movement deltas, `OPPOSITE_DIRECTION` for 180-turn prevention
- Wall wrap-around uses `(coord + delta + GRID_SIZE) % GRID_SIZE` — adding GRID_SIZE before modulo handles negative values correctly
- Self-collision checks `state.snake.some((seg, i) => i > 0 ...)` against the body BEFORE unshift/pop, so the tail cell is treated as occupied
- Game state is managed via a global `state` object returned by `resetState(previousHighScore?)`
- `state.direction` = current direction; `state.nextDirection` = queued input (applied at next tick)
- `spawnFood(snake)` re-rolls until it finds an unoccupied cell; pass current snake array
- Render pipeline: `clearRect` → fill background → draw snake (save/restore with glow) → draw food (save/restore with glow)
- Game loop: rAF drives rendering every frame; delta-time accumulator drives `update()` at fixed tick intervals
- `directionQueuedThisTick` flag is reset inside the game loop after each `update()` call, keeping input sync'd to tick boundaries
- Touch swipe controls mirror keyboard handler logic: same guards (`!gameRunning`, `isGameOver`, `isPaused`), same `directionQueuedThisTick` flag, same `OPPOSITE_DIRECTION` check
- Touch events: `touchstart` (passive) records start coords, `touchend` computes delta, `touchmove` (non-passive) calls `preventDefault()` to stop page scroll
- Swipe detection uses dominant axis (larger of abs dx/dy) with a 30px minimum threshold to filter accidental taps

## Gotchas
- PowerShell does not support `&&` for command chaining; use `;` instead
- Canvas `width`/`height` attributes (not CSS) control the drawing surface resolution
- Root `index.html` is the git-tracked canonical file; `ralph/projects/snake-game/index.html` is a parallel copy — keep them in sync
- The `projects/` directory is in `.gitignore` — use `git add -f` if you need to track files there
- The init rAF callback must zero `lastTimestamp` and `accumulator` to prevent burst ticks on first frame

## Dependencies
- None. Pure HTML5/CSS/JS, no external libraries.
- Canvas sizing depends on `window.innerWidth` / `window.innerHeight` and recalculates on resize