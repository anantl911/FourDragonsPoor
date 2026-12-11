# Qwen4 Scenes & Games — Evaluation Guide (evaluator only, never shown to the model)

This document is for the human evaluator. The model only ever sees one file at a
time: a task spec from `benchmarks/task/task_N/spec.md`. Paste that spec's text —
and nothing else — as the prompt.

| Task | Spec | Artifact |
|---|---|---|
| T1 Moonlit Harbour | `benchmarks/task/task_1/spec.md` | `t1_harbour.html` |
| T2 2048 | `benchmarks/task/task_2/spec.md` | `t2_2048.html` |
| T3 Neon Breakout | `benchmarks/task/task_3/spec.md` | `t3_breakout.html` |
| T4 Lunar Lander | `benchmarks/task/task_4/spec.md` | `t4_lunar.html` |
| T5 Particle Sandbox | `benchmarks/task/task_5/spec.md` | `t5_particles.html` |

## Run snapshot (fill in before starting)

| Field | Value |
|---|---|
| Machine | RTX 3050 Laptop 4 GB (sm_86), i5-11320H, 32 GB DDR4, PCIe 3.0 x4 |
| Model | Qwen4-35B-A3B **GSQ-RCO IQ3_S** (3.50 bpw) + Q8_0 n-gram table, `--ple-direct` |
| Engine | PolyStrata poly.12 `strata-poly` via `scripts/run_qwen4.sh` |
| KV mode (pick ONE, freeze it) | `basinkv` (BasinKV `int8`, Quest, resident 2048, cap 8) **or** `safe` (`--kv q8_0 --kv-resident 8192`) |
| Reasoning | **high** (not xhigh) for every task |
| Sampler | Freeze one setting for all tasks and record it. API recommendation: `"reasoning_effort":"high"`, temperature 0.7, top_p 0.95, top_k 20. If using the OpenCode `high` variant as-is, write that down instead — do not mix. |
| Input modality | **Text-only. No vision module/projector, no image inputs.** |
| Date / driver / browser | _fill in_ |

Quant calibration (evaluator context only): ISTA reports IQ3_S at 98.4% of the BF16
task average (measured at xhigh: AIME25 94.33, GPQA-Diamond 86.20, LiveCodeBench v6
72.19, Terminal-Bench 2.1 59.6, DeepSWE 61.1). Those numbers are at xhigh with the
BF16 n-gram; this run is at high with Q8_0 n-gram, so tasks are deliberately capped
at single-file, <~500 lines, vanilla Canvas complexity — hard enough to expose
instruction-following, state logic, collision/physics, and rendering quality,
without becoming a multi-file repo exercise.

**No-vision rule:** text-in / code-out. The model never sees a screenshot, reference
image, or rendered result, and there is no visual feedback loop. Screenshots are
taken by the human **after** generation for scoring and for the post only. Never
attach a screenshot to the model (not as a "fix this" prompt, and not as a reference
image), even if the chat UI offers image upload — this server has no vision
projector loaded, so image inputs would be ignored or error rather than understood.
Visual quality is scored by the human from the screenshot; functionality is scored
by playing/using the artifact.

## Protocol (same for every task)

1. Start the server **once** in the chosen mode, e.g.
   `scripts/run_qwen4.sh basinkv --detach` (or `safe`). Confirm `/health` is 200.
   (Attached mode also works: Ctrl+C now stops the server too.)
2. **Fresh conversation/session per task.** No carry-over context between tasks.
   A new session resets the prompt to the ~5k-token harness baseline even when the
   server is not restarted; the previous session's tokens do not pollute the new one.
3. Paste **only** the task's `spec.md` contents — text only, no image attachments,
   no extra instructions, no hints. In particular, do **not** meta-prompt the agent
   ("go implement task N from the folder, research it, use your tools"): in the T2
   trial that produced a research/QA detour, a wrong-path write loop, and a
   206k-token context blow-up with no artifact. The spec is the whole prompt.
4. **One generation only.** No "fix the bug" follow-up (with or without a screenshot),
   no manual code edits. A repaired artifact is a different benchmark — label it
   `REPAIRED` if you ever do one.
5. Save the artifact with the exact filename in the spec. Open it directly from
   disk (`file://`); it must not need a dev server.
6. Screenshot at **1280×720**, zoom 100%, using the per-task actions in the table
   below. The screenshot is for human scoring/posting only — it is **never sent
   back to the model**, which cannot see it.
7. Record per task: wall-clock generation time, output tokens if the UI/server
   reports them, file size/lines, console errors (open devtools console once),
   pass/fail per check.
8. Time budget per task: target ≤ ~2,500 visible code tokens (≈250–500 lines).
   At ~25 tok/s decode that is ~2–3 min/task including high thinking. All five
   should take roughly 10–18 min of generation plus screenshot time.

### Screenshot actions per task

| Task | Actions before screenshot |
|---|---|
| T1 Harbour | Open at 1280×720, wait 2.5 s, mouse at window centre |
| T2 2048 | Press Left, Down, Right, Up (arrow keys, ~300 ms apart), wait 600 ms |
| T3 Breakout | Click/press Enter to launch, wait 1.4 s with pointer centred |
| T4 Lunar | Wait 700 ms (ship falling under gravity, full HUD visible) |
| T5 Particles | Wait 1.2 s without touching the pointer |

## Scoring (100 points per task)

| Category | Points | What earns it |
|---|---:|---|
| Runs clean | 20 | Opens from `file://`, no console errors, not truncated, no external requests |
| Core functionality | 35 | The game/scene actually does the thing: moves merge, ball bounces, ship lands/crashes, particles emit |
| Spec compliance | 20 | Exact controls, seeded/deterministic behavior, HUD, states, restart/pause as specified |
| Visual quality | 15 | Composition, readability, color, no clipped/overlapping mess at 1280×720 |
| Polish/robustness | 10 | Resize-safe, dt-clamped animation, buttons all work, touch/mouse/keyboard as specified |

Automatic penalties: external CDN/asset/font dependency −20; needs a server −20;
blank/black screen or crash on load = 0 for the task. Screenshot the failure state
where possible — a broken-but-interesting result is still data.

Per-task functional checks (evaluator checklist):

- **T1:** loads clean · all elements present · beam rotates/toggles · boats bob, none clipped · parallax · resize keeps composition
- **T2:** seeded start reproducible · merge examples correct · no spawn on no-op · undo restores board+score · swipe · win/game-over overlays
- **T3:** launch · brick break + score · paddle angles ball · mouse+keyboard paddle · pause · level up · game over + restart
- **T4:** thrust+rotation · fuel drains only when thrusting · terrain/pad collision · gentle pad landing succeeds · slope/fast impact crashes · HUD correct · R restarts
- **T5:** seeded spiral on load · emit on hold · drag swirl · sliders work · pause/clear/regenerate · stays smooth (particle count capped)

## Results log (fill in during the run)

| Task | File | Gen time | Output tokens* | Lines / KB | Console clean? | Score /100 | Screenshot OK? | Notes (bugs observed) |
|---|---|---:|---:|---:|---|---:|---|---|
| T1 Harbour | `t1_harbour.html` | | | | | | | |
| T2 2048 | `t2_2048.html` | | | | | | | |
| T3 Breakout | `t3_breakout.html` | | | | | | | |
| T4 Lunar | `t4_lunar.html` | | | | | | | |
| T5 Particles | `t5_particles.html` | | | | | | | |

\* record only if the UI/server reports it; otherwise write `n/a` — never guess.

Total generation time: ______ · Total score: ______ / 500

## Fair-play notes for the eventual post

- State the KV mode, `high` reasoning, sampler, and quant up front.
- State **text-only / no vision**: the model generated code blind from the spec
  text; screenshots were captured afterward by a human and never fed back.
- Post the screenshot produced by the **first** generation for each task.
  If a task failed, say so plainly — broken first outputs are part of the data.
- Do not silently swap in a repaired file. A repaired rerun may be shown only
  if labelled as a second attempt with its own generation time.
- The interesting claim is narrow and defensible: *single-generation,
  single-file Canvas scenes/games, on a 4 GB laptop GPU, with a 3.5 bpw quant* —
  not general coding-agent competence.
