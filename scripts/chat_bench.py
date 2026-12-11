#!/usr/bin/env python3
"""Measure prefill and decode speed of a running OpenAI-compatible server on natural text.

One prompt, one request and one instruction go to any server (Strata, llama-server with BasinKV), so the
numbers can be compared between engines. The prompt is a real document (not synthetic filler: a repeated
pattern makes the model repeat one word, which flatters expert caches and prompt speed).

Each depth extends the previous prompt and asks the server to reuse what it already holds, so a long-context
curve costs the prefill of the deepest depth once. Token counts and rates come from the server's `timings`.
Stdlib only.

  python3 scripts/chat_bench.py --source runtime/src/llama.cpp/docs/build.md \
      --label "strata 128k" --depths 2000,8000,32000 --append profiles/compare.jsonl

Depth D is a target prompt length in tokens (the exact prompt_n is reported). Swap traffic is printed before
and after, so a run can be checked for writes to the swap file.
"""
import argparse, json, time, urllib.request

INSTRUCTION = ("Now forget the exact wording above. Write a detailed summary of the document, section by section, "
               "in about 300 words of continuous prose.")

def swap_out_pages():
    try:
        with open("/proc/vmstat") as fh:
            for line in fh:
                if line.startswith("pswpout "):
                    return int(line.split()[1])
    except OSError:
        pass
    return None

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
    ap.add_argument("--model", default="inkling")
    ap.add_argument("--source", required=True)
    ap.add_argument("--label", default="")
    ap.add_argument("--depths", default="2000,8000")
    ap.add_argument("--gen", type=int, default=256)
    ap.add_argument("--chars-per-token", type=float, default=4.2, help="first estimate; refined after the first request")
    ap.add_argument("--append", default="")
    a = ap.parse_args()
    depths = sorted({int(d) for d in a.depths.split(",") if d})

    with open(a.source, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    need = int(max(depths) * a.chars_per_token * 1.5) + 1000
    doc = (text.rstrip() + "\n\n") * (need // len(text) + 1)

    swap0 = swap_out_pages()
    results, cpt = [], a.chars_per_token
    for d in depths:
        body = {"model": a.model, "temperature": 0.0, "max_tokens": a.gen,
                "chat_template_kwargs": {"enable_thinking": False},
                "messages": [{"role": "user", "content": doc[:int(d * cpt)] + "\n\n" + INSTRUCTION}]}
        t0 = time.time()
        r = post(a.url, a.key, body)
        tm = r.get("timings", {})
        prompt_n = tm.get("prompt_n") or 0
        cached = tm.get("cached_n") or tm.get("cache_n") or 0
        new_n = max(0, prompt_n - cached)
        pms, dms = tm.get("prompt_ms") or 0, tm.get("predicted_ms") or 0
        gen = r.get("usage", {}).get("completion_tokens") or tm.get("predicted_n") or 0
        if prompt_n:
            cpt = len(doc[:int(d * cpt)]) / max(prompt_n - 40, 1)      # the instruction adds about 40 tokens
        head = " ".join(((r.get("choices") or [{}])[0].get("message") or {}).get("content", "").split())[:100]
        row = {"target": d, "prompt_n": prompt_n, "cached_n": cached, "new_n": new_n,
               "prompt_tps": round(1000.0 * prompt_n / pms, 2) if pms else None,           # over every prompt token
               "new_tps": round(1000.0 * new_n / pms, 2) if pms and new_n else None,       # over the tokens really prefilled
               "gen_n": gen, "decode_tps": round(1000.0 * gen / dms, 2) if dms else None,
               "draft_n": tm.get("draft_n"), "draft_accepted": tm.get("draft_n_accepted"),
               "wall_s": round(time.time() - t0, 1), "gen_head": head}
        results.append(row)
        print(f"  prompt {prompt_n:>7} tok ({cached:>6} cached, {new_n:>6} new) prefill {row['new_tps'] or row['prompt_tps']:>7} tok/s | "
              f"decode {gen:>4} tok @ {row['decode_tps']:6.2f} tok/s | drafts {row['draft_accepted']}/{row['draft_n']} | wall {row['wall_s']} s", flush=True)
        print(f"     wrote: {head}", flush=True)
    swap1 = swap_out_pages()
    summary = {"label": a.label, "source": a.source, "results": results,
               "swap_written_mib": round((swap1 - swap0) * 4 / 1024, 1) if swap0 is not None and swap1 is not None else None}
    print(json.dumps(summary))
    if a.append:
        with open(a.append, "a") as fh:
            fh.write(json.dumps(summary) + "\n")

if __name__ == "__main__":
    main()
