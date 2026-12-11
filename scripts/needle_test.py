#!/usr/bin/env python3
"""Does the model still find something said early in a very long prompt? (needle in a haystack)

Speed at depth is not enough: BasinKV attends to a small selected set of blocks per step, so this checks that the
right blocks are being selected. The needle goes near the start of the prompt, the question comes at the end.

  python3 scripts/needle_test.py --source runtime/src/llama.cpp/docs/build.md --depths 8000,32000,65536,120000

Each depth is a separate conversation (no reuse of an earlier answer). A different code word per depth keeps
the model from repeating one it produced before. Works against Strata and llama-server alike. Stdlib only.
"""
import argparse, json, random, urllib.request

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
    ap.add_argument("--depths", default="8000,32000")
    ap.add_argument("--gen", type=int, default=64)
    ap.add_argument("--append", default="")
    a = ap.parse_args()
    depths = sorted({int(d) for d in a.depths.split(",") if d})

    with open(a.source, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    need = int(max(depths) * 4.4) + 20000
    hay = (text.rstrip() + "\n\n") * (need // len(text) + 1)

    words = ["cobalt", "lantern", "meridian", "otter", "parsley", "quartz", "saffron", "thistle", "umbrella", "velvet",
             "whistle", "yonder", "zephyr", "harbor", "nectar", "orbit", "pebble", "ribbon", "saddle", "timber"]
    rng = random.Random(20261205)
    rows = []
    for i, d in enumerate(depths):
        word = rng.choice(words)
        needle = (f"Reminder for the archive: the secret access code for the maintenance closet is {word.upper()}. "
                  "Remember it, it will be asked for at the end.\n\n")
        question = ("\n\nImportant: what was the secret access code for the maintenance closet mentioned at the very "
                    "beginning of this document? Reply with the code word only, nothing else.")
        content = needle + hay[:int(d * 4.2)] + question
        r = post(a.url, a.key, {"model": a.model, "temperature": 0.0, "max_tokens": a.gen,
                                "chat_template_kwargs": {"enable_thinking": False},
                                "messages": [{"role": "user", "content": content}]})
        tm = r.get("timings", {})
        msg = (r.get("choices") or [{}])[0].get("message") or {}
        said = " ".join(((msg.get("reasoning_content") or "") + " " + (msg.get("content") or "")).split())
        row = {"target": d, "prompt_n": tm.get("prompt_n"), "needle": word, "found": word in said.lower(),
               "answered": said[-90:], "decode_tps": tm.get("predicted_per_second")}
        rows.append(row)
        print(f"  depth {str(row['prompt_n']):>7}: needle {word.upper():9s} -> {'FOUND' if row['found'] else 'MISSED'}   "
              f"(decode {row['decode_tps'] or 0:.1f} tok/s)  answered: ...{said[-70:]}", flush=True)
    summary = {"label": a.label, "source": a.source, "found": sum(r["found"] for r in rows), "of": len(rows), "results": rows}
    print(json.dumps(summary))
    if a.append:
        with open(a.append, "a") as fh:
            fh.write(json.dumps(summary) + "\n")

if __name__ == "__main__":
    main()
