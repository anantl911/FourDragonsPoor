#!/usr/bin/env python3
"""Benchmark a running Strata server through its OpenAI-compatible chat endpoint.

Stdlib only. Each depth uses new filler text (fresh seed) so the prompt cache cannot
inflate the numbers; token counts and rates come from the server's own `timings`.
Also reports how many bytes the Strata processes wrote to disk during the run.

  python3 scripts/strata_bench.py [--url http://127.0.0.1:8080] [--key KEY]  # no key by default
      [--label TEXT] [--depths 500,4000,16000] [--gen 256] [--append FILE.jsonl]

Depth D is a target prompt length in tokens (the exact prompt_n is reported).
"""
import argparse, json, os, random, re, subprocess, sys, time, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import filler_text  # noqa: E402

TASK = "Now forget the list above. Write the whole numbers from 1 to 400 in order, one per line, and nothing else."

def procs():
    out = subprocess.run(["pgrep", "-f", "strata-inkling|strata.py"], capture_output=True, text=True).stdout.split()
    return [int(p) for p in out]

def written(pids):
    total = 0
    for p in pids:
        try:
            with open(f"/proc/{p}/io") as fh:
                for line in fh:
                    if line.startswith("write_bytes:"):
                        total += int(line.split()[1])
        except OSError:
            pass
    return total

def post(url, key, body, timeout=7200):
    headers = {"Content-Type": "application/json"}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8080/v1/chat/completions")
    ap.add_argument("--key", default="", help="only if the server was started with a key (ours are not)")
    ap.add_argument("--label", default="")
    ap.add_argument("--depths", default="500,4000")
    ap.add_argument("--gen", type=int, default=256)
    ap.add_argument("--append", default="")
    a = ap.parse_args()
    depths = sorted({int(d) for d in a.depths.split(",") if d})

    pids = procs()
    w0 = written(pids)
    results = []
    for i, d in enumerate(depths):
        rng = random.Random()
        seed = rng.randrange(1 << 30)
        text = filler_text(d, seed=seed)           # new filler per run and depth: the prompt cache cannot inflate the numbers
        body = {"model": "inkling", "temperature": 0.0, "max_tokens": a.gen,
                "chat_template_kwargs": {"enable_thinking": False},
                "messages": [{"role": "user", "content": text + "\n\n" + TASK}]}
        t0 = time.time()
        r = post(a.url, a.key, body)
        tm = r.get("timings", {})
        row = {"target": d, "prompt_n": tm.get("prompt_n"), "cache_n": tm.get("cache_n"),
               "prompt_tps": round(tm.get("prompt_per_second", 0), 2), "gen_n": tm.get("predicted_n"),
               "decode_tps": round(tm.get("predicted_per_second", 0), 2),
               "draft_n": tm.get("draft_n"), "draft_accepted": tm.get("draft_n_accepted"),
               "wall_s": round(time.time() - t0, 1), "seed": seed}
        results.append(row)
        print(f"  prompt {row['prompt_n']:>6} tok (cache {row['cache_n']}) @ {row['prompt_tps']:8.2f} tok/s | "
              f"decode {row['gen_n']} tok @ {row['decode_tps']:6.2f} tok/s | drafts {row['draft_accepted']}/{row['draft_n']} | wall {row['wall_s']} s", flush=True)
    w1 = written(procs())
    summary = {"label": a.label, "results": results, "disk_written_mib": round((w1 - w0) / 1048576, 2)}
    print(json.dumps(summary))
    if a.append:
        with open(a.append, "a") as fh:
            fh.write(json.dumps(summary) + "\n")

if __name__ == "__main__":
    main()
