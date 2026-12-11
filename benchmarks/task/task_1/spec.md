# T1 — Moonlit Harbour

Create exactly one self-contained HTML file named `t1_harbour.html`.

## Constraints

- Vanilla HTML/CSS/JS in one file. No CDN, external assets, fonts, images, or JS
  modules. Must run by opening the file directly.
- Compact readable code, at most 5 short comments.
- Use `requestAnimationFrame` with a clamped delta time. Handle window resize.

## Scene requirements

An animated 2D Canvas scene, logical size 1280x720, scaled to fit the window
while preserving aspect ratio, letterboxed on a near-black background.

Palette: sky gradient from `#162a52` at top to `#f4a261` near the horizon; sea from
`#0b3d5c` to `#06202f`; moon `#f8ecd1`; lighthouse red/white with a warm translucent beam.

Required layer order (back to front):

1. Sky gradient and 90 small stars (deterministic pseudo-random seed 12345).
2. Moon upper-right with a soft halo.
3. Distant mountain silhouette spanning the width.
4. Far wave band and a harbour silhouette row: about 10 warehouse/roof shapes
   with some small lit windows.
5. Lighthouse on dark rocks at the right side, roughly x=1080, base at the horizon.
   Its beam rotates slowly (full rotation about 9 seconds) and is drawn with
   additive blending. Clicking the lighthouse toggles the beam on/off.
6. Mid wave bands moving at different speeds.
7. Three boats drawn with vector shapes: a sailboat left-of-centre, a fishing boat
   centre-right, and a small buoy in the foreground. Each bobs and sways with a
   different phase. No boat may be clipped by the canvas edge.
8. Foreground waves plus short vertical reflection strokes under the moon,
   the lighthouse, and the boats, shimmering over time.
9. A shooting star every roughly 9 seconds: brief bright streak that fades.

Interaction: horizontal mouse movement adds subtle parallax (max +/-10 px,
more for nearer layers, less for sky/moon). No HUD text except, optionally, a tiny
hint in the bottom-left corner that fades out completely after 4 seconds.

## Required behavior

- Moon, mountains, lit harbour, lighthouse with rotating beam, all three boats,
  and reflections are visible in the 1280x720 logical scene.
- Water and boats animate smoothly; clicking the lighthouse toggles the beam.
- Parallax responds to horizontal mouse movement; resize preserves composition.
