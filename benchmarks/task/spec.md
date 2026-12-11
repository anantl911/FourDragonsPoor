# Super Mario Bros. World 1-1 — Research & Build Spec

A vanilla HTML5 Canvas implementation of **Super Mario Bros. (NES), World 1-1**,
the first and tutorial level. No external dependencies.

---

## 1. RESEARCH: What makes the game what it is

### 1.1 Core look & feel
- Pixel-art sprite style on a solid color sky backdrop (classic blue `#5c94fc`).
- The world is built from **16×16 tile** units: ground, bricks, `?` blocks, pipes, stairs.
- Horizontal auto-scroller; the camera follows Mario smoothly and never shows past
  the level end or scrolls while paused on a screen boundary.
- Flat, left-to-right design with rising terrain (pipes/stairs) and hazards (gaps).

### 1.2 Gameplay mechanics
- **Movement:** run right / walk left; momentum + acceleration; a **run** (hold B) ~2× walk speed.
- **Jump:** A-button jump. **Variable jump height** — held longer = higher; tap = hop.
- **Gravity & ground physics** tuned so the longest gap is always just barely crossable.
- **Coins:** collecting coins raises score (+200 each); **100 coins = +1 extra life**.
- **Enemies:**
  - *Goomba* — patrols, turns around at walls and ledges (won't run off cliffs).
  - *Koopa Troopa* (green) — patrols; stomp flattens it then you can kick its shell.
- **Enemy kills:** stomp from above squashes; a kicked shell / fireball / star mode clears groups.
- **Power-ups:** *Mashroom* grows small Mario into **Super Mario** (can break bricks, takes an extra hit);
  *Fire Flower* makes you Fire Mario and lets you throw fireballs.
- **Star / Super Star** — brief temporary invincibility; touching any enemy destroys it.
- **Hurt rule:** hit while Small → lose life; hit while Big → shrink to Small (no immediate life loss).
  Fitting into a pipe or bumping the ceiling while Big forces you to small.
- **Pipes** lead into hidden bonus rooms (a coin room in 1-1). Standing on a pipe and pressing down enters it.
- **Pits / gaps:** falling in = instant death.

### 1.3 Level 1-1 specifics (the scope)
- **Length:** ~400 tile-columns wide, with the classic beat order:
  1. Opening ground + one Goomba (first kill tutorial).
  2. The golden `?` block that yields a coin (Miyamoto's "make the player happy" loop).
  3. A small house of blocks containing a **Mushroom** power-up.
  4. Three pipes of increasing/decreasing height to teach jump momentum.
  5. Hidden **1-Up** block before the first pit.
  6. A gap, then more Goombas and a fire-power `?`.
  7. The brick you chip for coins, then a **Starman** in another brick.
  8. The green Koopa Troopa and a row of Goombas while star-powered.
  9. The two pyramid hard-block structures with the middle gaps.
  10. Final staircase to the **flagpole**.
- **Timer:** starts at **400**, counts down; reaching 0 kills you. Touching the flag ends it.
- **Flagpole goal:** touch it to clear the level; higher arrival + remaining time = more points.

### 1.4 UI / HUD
- Title screen with castle, flag, and "PRESS START".
- In-game HUD across the top: Mario avatar + `x Lives`, `WORLD 1-1` label, score, and timer.
- Death animation, extra-life flashes on hitting 100/200... coins.
- Level-cleared / Game Over screens.

---

## 2. BUILD SPEC

### 2.1 Scope (this build)
- One level: the beat-ordered World 1-1 layout above.
- Top-down-free side view, 240px tall canvas × ~768 wide viewport, tiled at T=16px scaled 2×.

### 2.2 Systems
1. **Fixed-timestep game loop** (rAF + accumulator) for stable physics; render interpolation optional.
2. **Input manager:** keyboard (← → ↑ / A D W or WASD, Space/A = jump, Shift/B = run).
3. **Tile collision engine:** AABB vs grid, resolved per axis, with one-way top platforms (stairs/pipes you stand on) and fully-solid ground/bricks.
4. **Player controller:** accel/run/friction, gravity, variable-height jump, state machine
   (idle/walk/jump/fall/dead/enter-pipe). Size = small/big; brick-breaking when big.
5. **Enemies:** Goomba AI (patrol+turn at walls/ledges) and Koopa shell kick physics.
6. **Items & pickups:** coins, mushrooms (grow), flowers (fire), star, 1-up hidden block.
7. **Camera** following player with clamps; scroll-stop near end.
8. **HUD + screens:** title, play, death, game-over, level-cleared.
9. **Sound optional:** WebAudio beeps without external files.

### 2.3 Data / content representation
- Level authored as a **string grid per screen** (each screen = full-width tile row set),
  concatenated horizontally — matches NES "scroll-stop between screens" design.
- Tile enum: `EMPTY, GROUND, BRICK, Q_COIN, Q_POWERUP, Q_STAR, STEP_UP(=one-way), PIPE`.

### 2.4 File layout (no CDN/HTTP deps)
- Single self-contained `index.html` — markup + CSS + game logic inline so it runs from disk by double-clicking.

### 2.5 Acceptance criteria
- Playable from title → level clear; all lives lost shows Game Over.
- Run/walk, variable jump, gravity feel right (longest gap just crossable).
- Goomba stomps & Koopa shell works; coins, power-ups, star, hidden 1-up function.
- HUD updates with score/lives/timer; flagpole ends the level with a points reward.

---

## 3. IMPLEMENTATION → see `index.html`
