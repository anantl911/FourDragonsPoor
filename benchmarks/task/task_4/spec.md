# T4 — Lunar Lander

Create exactly one self-contained HTML file named `t4_lunar.html`.

## Constraints

- Vanilla HTML/CSS/JS in one file. No CDN, external assets, fonts, images, or JS
  modules. Must run by opening the file directly.
- Compact readable code, at most 5 short comments.
- Use `requestAnimationFrame` with clamped delta time and substeps for collision.
  Handle resize.

## Game requirements

Implement a 2D Lunar Lander on a Canvas, logical size 1280x720, scaled to fit:

- Physics constants: gravity 30 px/s^2 downward; main thrust acceleration 90 px/s^2
  along the ship's nose; rotation speed 2.6 rad/s; fuel 100 units, thrust drains
  35 units/s (rotation is free). Ship is about 34 px wide, nose pointing up at angle 0.
- Start state: ship at (240, 110), angle 0, velocity (12, 0) px/s, full fuel.
- Terrain: generated with a seeded mulberry32(777) into points roughly every 80 px
  across the width, y between 430 and 610, forming a continuous polyline you can
  collide with segment-by-segment. Force one flat landing pad: the segment from
  x=860 to x=1030 at y=560 is horizontal; mark it clearly (bright edge + pad lights).
  Pad width must be at least 160 px.
- Wind: changes every 6 seconds to a value in [-18, 18] px/s (seeded), applies as
  horizontal acceleration, and is displayed in the HUD. It must not change mid-second.
- Controls: Up/W = thrust, Left/A = rotate counter-clockwise, Right/D = rotate
  clockwise, P = pause, R = restart. Touch buttons are optional; keyboard is required.
- Exhaust particles while thrusting; stars and a distant mountain layer for depth.
- HUD (top-left, monospace, always readable): vertical speed, horizontal speed,
  altitude above terrain below the ship, fuel bar/number, wind, and angle.
- Landing judgement on terrain contact: SUCCESS only if contact is on the flat pad
  AND downward speed <= 18 px/s AND horizontal speed <= 10 px/s AND angle deviation
  from upright <= 0.18 rad. Success shows a landed confirmation with the touchdown
  speeds. Any other terrain contact is a crash: explosion particles, ship hidden,
  "CRASHED" shown with the impact speeds. Both end states offer R to restart.
  Leaving the top/side edges wraps x around and clamps y at the top (no escaping).
- R fully resets ship, fuel, wind timer, and particles, keeping the same terrain.

## Required behavior

- Thrust, rotation, fuel drain (only while thrusting), and wind behave as specified.
- A gentle pad landing succeeds; hitting a slope or the pad too fast crashes.
- HUD values update live; R restarts cleanly.
