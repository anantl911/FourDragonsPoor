# FourDragonsPoor

Run large mixture-of-experts LLMs on a **4 GB VRAM laptop GPU** — Qwen4-35B-A3B,
Swift Inkling 2 Mini, and Ornith-1.5-35B-A3B — by keeping experts in system RAM
and streaming only what each token needs over PCIe. Everything (sources,
toolchain, models, caches, logs) lives inside this project folder; nothing is
installed system-wide. Clone, run the coordinator, pick a model.

> ⚠️ **SSD heat warning (Qwen4 PLE):** Qwen4’s n-gram (PLE) table is read from
> the SSD during inference. With the default `--ple-direct` mode the drive is
> active continuously and can reach **70–73 °C** in sustained sessions. Mitigation:
> drop `--ple-direct` from the Qwen4 args in `config/qwen4-*.json` to use the
> default mmap mode — the OS page cache then serves hot rows from RAM (SSD stays
> in the 40s °C in our 256K test) at the cost of ~10 GB additional resident
> cache on long prompts. Monitor with `nvme smart-log` / your hwmon sensor and
> take breaks on long runs either way.

## Quickstart (Ubuntu)

Prerequisites: NVIDIA driver (`nvidia-smi` sees your GPU), `git`, `python3`,
`curl`. ~90 GB free disk for the full Qwen4 set (less for other models).

```bash
git clone https://github.com/anantl911/FourDragonsPoor.git
cd FourDragonsPoor
./coordinator.sh          # interactive: model → engine/mode → run
```

The coordinator fetches pinned runtime + model files into this folder, then
launches the model’s script in `scripts/`. Non-interactive examples:

```bash
./coordinator.sh --model qwen4 --mode basinkv-vision --run
./coordinator.sh --model qwen4 --mode safe --setup-only
./coordinator.sh --model inkling --engine poly --run
./coordinator.sh --model ornith --engine zellige --run --effort medium
```

**Windows:** use WSL2 with Ubuntu and run the identical `./coordinator.sh`
inside it (the launchers and Linux builds are bash-oriented; the `windows/*.bat`
shims in this repo are legacy helpers, not the supported path).

## Models & engines

| Model | Files (download size) | Engine | Modes |
|---|---|---|---|
| Qwen4-35B-A3B GSQ-RCO IQ3_S | shard 16.6 GB + Q8_0 n-gram 21.8 GB (+ vision 0.9 GB optional) | PolyStrata | `safe` exact q8 KV-resident · `basinkv` sparse 262K · `basinkv-vision` basinkv + CPU vision encoder |
| Swift Inkling 2 Mini GSQ IQ3_S | 11.4 GB | PolyStrata or Zellige | PolyStrata dense q8_0 · Zellige llama.cpp BasinKV |
| Ornith-1.5-35B-A3B Q4_K_M | 21.7 GB | Zellige | llama.cpp BasinKV, 262K context |

All servers are loopback-only (`127.0.0.1:8080`), keyless (no API key anywhere),
and OpenAI-compatible with tool calling. Thinking effort per model:
Qwen4 `off|low|high|xhigh`, Inkling `none|minimal|low|medium|high|xhigh|max`,
Ornith per `run_orinth.sh` profiles. Per-request `reasoning_effort` always wins
over server defaults.

Measured on the reference machine (RTX 3050 Laptop 4 GB, i5-11320H, 32 GB RAM):
Qwen4 BasinKV prefills a 254,614-token prompt at ~200 tok/s and decodes
~25 tok/s falling to ~16–18 tok/s at full context; see `benchmarks/evaluation.md`.

## Pinned versions (what “fetch” downloads)

The snapshot branch `q4-ple-enabled` pins exactly the versions this folder was
developed on — re-running setup years later reproduces them, not future releases:

| Component | Pin |
|---|---|
| PolyStrata (`strata-poly`) | commit `461eeedf3863208539302fe731624cfc2dbfd16e` (v0.2.20-poly.12), built from source, sm_86 |
| Strata Terminal (serve layer/python) | v0.2.26 / control 0.1.74 (pinned release installer) |
| Zellige BasinKV | llama.cpp `ca123ba76311290ec6ab041dd2058fed8d9f03d2` + `zellige-ai/basinkv` `b57cbb9e32d259c71356d2ab4ae47db08f2a8854`, plus `patches/` below |
| Local engine patches | `patches/pr_33256.diff` (llama.cpp VRAM-reserve fix) + `patches/inkling_keep_full_expert_copy.diff`, applied by `scripts/build_runtime.sh` |
| CUDA toolchain | 12.8 via project-local micromamba 2.10.0 (`scripts/bootstrap_toolchain.sh`) |
| Models | ISTA GSQ-RCO IQ3_S + Q8_0 n-gram · ukisai Swift IQ3_S · ornith-ai Q4_K_M · Unsloth mmproj-BF16 @ `85a51187` (902,822,144 B, SHA-256 checked) |
| Python downloader | `huggingface_hub==2.5.0` in project `.venv` |

## Layout

```
coordinator.sh          entry point: model/engine selection → fetch → run
patches/                local engine patches (llama.cpp fixes, see above)
scripts/
  fetch_runtime.sh      build PolyStrata and/or Zellige runtime (pinned)
  fetch_model.sh        download model (+ optional vision) into models/
  build_runtime.sh      Zellige BasinKV llama.cpp build (pinned + patches)
  run_qwen4.sh          Qwen4 launcher: safe | basinkv | basinkv-vision
  run_inkling.sh        Inkling launcher (PolyStrata dense q8)
  run_orinth.sh         Ornith launcher (Zellige BasinKV)
  run_server.sh         Inkling on Zellige BasinKV
  run_poly.sh           legacy PR435 PolyStrata launcher
  run_strata.sh         Strata prebuilt launcher (Inkling)
  install_strata.sh     pinned Strata terminal installer (v0.2.26)
  common.sh             shared paths + project-local isolation (HOME/caches/tmp)
config/                 run configs (config.env + per-mode engine configs)
benchmarks/             scene/game benchmark specs + evaluation guide
models/  runtime/  state/  .venv/   (gitignored: fetched/built locally)
```

Attached launchers stop the server on Ctrl+C. Detached servers stop with the
matching `--stop` (e.g. `scripts/run_qwen4.sh basinkv-vision --stop`).

## Reset

Everything generated is reproducible: `rm -rf models runtime state .venv` and
re-run `./coordinator.sh`. Downloaded model files are the only irreplaceable
local state (they re-download from Hugging Face).

## Troubleshooting

- **Port already answers:** another server is running — stop it with that
  launcher’s `--stop` (mode matters for Qwen4: `safe|basinkv|basinkv-vision`).
- **Build fails:** check `nvidia-smi` sees the GPU and rerun; builds resume
  in `runtime/build/`. Toolchain problems: delete `runtime/toolchain` and refetch.
- **Logs:** `state/tmp/4gbport/<mode>/` (engine + serve logs per launcher).
- **SSD hot under Qwen4:** see the warning at the top (mmap instead of `--ple-direct`).

## Credits

PolyStrata & Strata (SimplexAI Labs / Niko1221), llama.cpp (ggml-org),
Zellige BasinKV, and the model authors (Qwen, ISTA DASLab, Unsloth, ukisai,
ornith-ai). Model weights are downloaded from Hugging Face under their own
licenses (Apache-2.0 for the Qwen4/Inkling/Ornith releases used here); this
repository redistributes no weights or binaries — only scripts, configs,
patches, and docs. Code in this repo: MIT (see `LICENSE`).
