# T5 — Particle Gravity Sandbox

Create exactly one self-contained HTML file named `t5_particles.html`.

## Constraints

- Vanilla HTML/CSS/JS in one file. No CDN, external assets, fonts, images, or JS
  modules. Must run by opening the file directly.
- Compact readable code, at most 5 short comments.
- Use `requestAnimationFrame` with clamped delta time, cap `devicePixelRatio` at 2,
  handle resize (keep existing particles, just resize the canvas).

## Scene requirements

Implement a full-window Canvas particle sandbox:

- On load, seed a mulberry32(99) RNG and prefill about 700 particles arranged in a
  spiral ring around the centre of the screen: each particle gets a radius and angle
  from the seeded RNG, positioned on a loose spiral, with velocity mostly tangent to
  the ring plus a small outward component. Colour particles by speed (HSL hue shift).
- Physics per particle: gravity (adjustable, default 60 px/s^2), velocity damping
  light enough to stay lively, soft wall bounce with damping 0.98. Hard cap 5000
  particles; when over cap, recycle the oldest.
- Interaction: holding the mouse or touch emits particles at the pointer at the
  slider rate. Dragging applies a swirl force around the pointer (attraction plus a
  perpendicular component) so dragging through the field visibly stirs it. Releasing
  stops emission and force.
- Trails: instead of clearing fully each frame, fill with a translucent black whose
  alpha comes from the Trail slider (0.85 to 1.00). Clear button resets to solid black.
- Control panel (top-left, compact, semi-transparent, must not cover the centre):
  sliders for Gravity (0-300 px/s^2), Emission (0-600 particles/s), Trail (0.85-1.00);
  buttons Pause/Resume, Clear, Regenerate (re-runs the seeded spiral prefill).
- Keys: Space = pause/resume, C = clear, G = cycle gravity presets 0 / 60 / 180.
- Performance guard: if frame time stays above ~24 ms, automatically halve the
  effective emission rate (note it in the panel as "auto quality").

## Required behavior

- The seeded spiral is present on load with no input.
- Holding the pointer emits particles; dragging stirs them with a swirl force.
- All sliders, buttons, and keys work; pause freezes motion; Regenerate reproduces
  a similar spiral; particle count stays capped.
