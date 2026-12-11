# T2 — 2048

Create exactly one self-contained HTML file named `t2_2048.html`.

## Constraints

- Vanilla HTML/CSS/JS in one file. No CDN, external assets, fonts, images, or JS
  modules. Must run by opening the file directly.
- Compact readable code, at most 5 short comments.
- Handle window resize. Prevent arrow-key page scrolling.

## Game requirements

Implement a complete, polished 2048 game:

- Dark page background, centred board (max width about 520 px) with a 4x4 grid of
  rounded tiles. Tile colours must be visually distinct and reached 2048 readable.
- Header showing title, Score, Best (persist in `localStorage` inside try/catch so
  `file://` restrictions cannot crash the game), Undo button, and New Game button.
- Controls: arrow keys and WASD, plus touch/pointer swipe (threshold 24 px).
  U = undo, R = restart.
- Deterministic RNG for ALL spawns. Use exactly this mulberry32(seed) generator:
  `function mulberry32(a){return function(){a|=0;a=a+0x6D2B79F5|0;var t=Math.imul(a^a>>>15,1|a);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296}}`
  Spawn rule: collect empty cells in row-major order, choose index
  `floor(rng()*empties.length)`, value = `rng() < 0.9 ? 2 : 4`.
  New Game reseeds with seed 42 and spawns exactly 2 tiles.
- Move rules: tiles slide and merge correctly; each tile merges at most once per
  move (e.g. `[2,2,2,2]` moving Left becomes `[4,4,0,0]`; `[2,2,4,0]` Left becomes
  `[4,4,0,0]` with score +4). Exactly one spawn after a move that changes the board;
  no spawn after a move that changes nothing. Score increases by merged values.
- Undo restores the exact previous board and score, one step only, and disables
  itself when there is nothing to undo.
- Reaching 2048 shows a "You win" overlay with a Keep Going button; play can
  continue. When no moves remain, show a Game Over overlay with the final score
  and a Try Again button. R or New Game fully resets (including the RNG seed).

## Required behavior

- The seeded starting board is reproducible across reloads and after New Game.
- Merges follow the examples above; no spawn occurs on a no-op move.
- Undo, win overlay (once, with working Keep Going), and game-over overlay
  (with working Try Again) all function.
