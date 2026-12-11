# T3 — Neon Breakout

Create exactly one self-contained HTML file named `t3_breakout.html`.

## Constraints

- Vanilla HTML/CSS/JS in one file. No CDN, external assets, fonts, images, or JS
  modules. Must run by opening the file directly.
- Compact readable code, at most 5 short comments.
- Use `requestAnimationFrame` with clamped delta time; substep the ball physics so
  it cannot tunnel through bricks or the paddle at level speeds. Handle resize.

## Game requirements

Implement Neon Breakout on a Canvas with logical size 900x560, scaled to fit the
window preserving aspect ratio:

- Dark background (`#070b18`) with a faint grid. Neon styling: glowing paddle and
  ball, five brick rows in distinct colours (top row worth the most points).
- Bricks: 5 rows x 8 columns, small gaps, top row clearly worth more than the
  bottom (50/40/30/20/10 points). A brick disappears after one hit and emits a
  short particle burst (cap total live particles at about 80).
- Paddle: about 120x14 px near the bottom. Move with mouse, touch drag, and
  ArrowLeft/ArrowRight or A/D. Clamp to the play field.
- Ball: radius about 8 px. Before launch it sits glued to the paddle and the text
  "Click or press Enter to launch" is shown. Launch angle about 60 degrees upward.
  Base speed 260 px/s, +8 px/s per brick broken, capped at 420 px/s. After every
  bounce, renormalise speed and enforce a minimum vertical component so the ball can
  never travel nearly horizontally forever.
- Paddle bounce: exit angle depends on where the ball hits the paddle (centre =
  straight up, edges = up to about 65 degrees). Side hits on bricks must reflect
  horizontally, top/bottom hits vertically.
- HUD: Score, Lives (start 3), Level. Losing the ball costs a life and returns to
  the glued-ball ready state. Clearing all bricks increments the level, rebuilds
  the wall, and raises base speed by 10%.
- States: ready, playing, paused (P or Esc), game over (lives exhausted, final
  score shown, click/Enter/R restarts), and a level-clear banner. R restarts at
  any time. Buttons/overlays must never trap the player: every state has a clear
  way forward shown on screen.

## Required behavior

- Launch works; the ball breaks bricks with correct reflection and score changes.
- Paddle control works by mouse and keyboard; paddle hit position angles the ball.
- Pause/resume works; losing all lives reaches a restartable game-over state.
