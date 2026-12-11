#!/usr/bin/env python3
"""Start llama-server with a given configuration, run fixed measurements, report one compact summary.

Stdlib only. The server log is kept in memory (and optionally mirrored to one file that is
overwritten on every run). Results are printed as JSON and optionally appended as one line
to a JSONL file. Nothing else is written.

  python3 scripts/bench.py --server PATH -m MODEL [--label TEXT] [--depths 0,8192,32768]
      [--gen 128] [--port N] [--append FILE.jsonl] [--log FILE] [--keep] -- <llama-server args...>

Depth D means: prefill D filler tokens, then generate --gen tokens; prompt t/s and decode t/s
come from the server's own timings for that request. Depth 0 uses a ~10 token prompt.
"""
import argparse, json, os, random, re, socket, subprocess, sys, threading, time, urllib.error, urllib.request

WORDS = ("river mountain lantern harbor meadow anchor thicket compass ember gravel harvest ivory "
         "jungle kernel lattice marble nectar orchard prairie quartz ribbon saddle timber velvet "
         "willow zephyr beacon canyon delta fabric glacier hollow insect juniper kettle legacy "
         "museum nomad oasis pillar quest raft shelter terrace urn vessel whistle yarn zenith "
         "amber basil cedar dune eclipse flint grove heather iris jade knoll lark moss nettle "
         "olive pine quill reed sage thistle umber violet wren yew alder briar clover dahlia").split()

def filler_text(target_tokens, seed=1234, tpw=1.80):
    """Deterministic varied sentences of about `target_tokens` tokens (measured 1.80 tokens per word with this
    vocabulary on Inkling; llama-server callers tokenize and slice, Strata reports the true count)."""
    rng = random.Random(seed)
    n_words = max(1, int(target_tokens / tpw))
    out, i = [], 0
    while i < n_words:
        k = rng.randint(7, 16)
        sent = " ".join(rng.choice(WORDS) for _ in range(k))
        out.append(f"{sent.capitalize()} {rng.randint(100, 9999)}.")
        i += k + 2
    return "\n".join(out)

def http(port, path, body=None, timeout=6000):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}")
    data = None
    if body is not None:
        req.add_header("Content-Type", "application/json")
        data = json.dumps(body).encode()
    with urllib.request.urlopen(req, data=data, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))

def free_port(start):
    for p in range(start, start + 50):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            if s.connect_ex(("127.0.0.1", p)) != 0:
                return p
    raise SystemExit("no free port")

class Sampler(threading.Thread):
    def __init__(self, pid):
        super().__init__(daemon=True)
        self.pid, self.stop = pid, threading.Event()
        self.peak = dict(vram_mib=0, pcie_gen=0, pcie_width=0, gpu_util_pct=0, temp_c=0, power_w=0, vmlck_mib=0, vmrss_mib=0)
    def run(self):
        q = "memory.used,pcie.link.gen.current,pcie.link.width.current,utilization.gpu,temperature.gpu,power.draw"
        while not self.stop.is_set():
            try:
                raw = subprocess.check_output(["nvidia-smi", f"--query-gpu={q}", "--format=csv,noheader,nounits"],
                                              text=True, stderr=subprocess.DEVNULL, timeout=4).strip().splitlines()[0]
                for k, v in zip(("vram_mib", "pcie_gen", "pcie_width", "gpu_util_pct", "temp_c", "power_w"), raw.split(",")):
                    v = float(v)
                    if v > self.peak[k]:
                        self.peak[k] = v
            except (OSError, ValueError, IndexError, subprocess.SubprocessError):
                pass
            try:
                with open(f"/proc/{self.pid}/status") as fh:
                    for line in fh:
                        if line.startswith("VmLck:"):
                            self.peak["vmlck_mib"] = max(self.peak["vmlck_mib"], int(line.split()[1]) / 1024)
                        elif line.startswith("VmRSS:"):
                            self.peak["vmrss_mib"] = max(self.peak["vmrss_mib"], int(line.split()[1]) / 1024)
            except (OSError, ValueError, IndexError):
                pass
            self.stop.wait(1.0)

KEY = re.compile(r"(model buffer size|compute buffer size|KV buffer size|kv_cache: size|memory_recurrent: size|memory.break|"
                 r"pinned|MoE cache size|layers, .* slots|OasisKV|oasiskv|BasinKV|worst-case|graph nodes|graph splits|"
                 r"W |E |failed|out of memory)", re.I)
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")

def start_server(cmd, log):
    """Run the server on a pseudo-terminal so its log is line-buffered like it is for a user,
    and nothing is lost when the process is killed. Returns the Popen object."""
    import pty
    master, slave = pty.openpty()
    proc = subprocess.Popen(cmd, stdout=slave, stderr=slave, stdin=subprocess.DEVNULL, close_fds=True)
    os.close(slave)
    def drain():
        buf = b""
        while True:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            buf += chunk
            parts = re.split(rb"[\r\n]", buf)
            buf = parts.pop()
            for p in parts:
                line = ANSI.sub("", p.decode("utf-8", "replace")).rstrip()
                if line:
                    log.append(line)
    threading.Thread(target=drain, daemon=True).start()
    return proc

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--server", required=True)
    ap.add_argument("-m", "--model", required=True)
    ap.add_argument("--label", default="")
    ap.add_argument("--depths", default="0")
    ap.add_argument("--gen", type=int, default=128)
    ap.add_argument("--port", type=int, default=8079)
    ap.add_argument("--append", default="")
    ap.add_argument("--log", default="")
    ap.add_argument("--keep", action="store_true", help="print every key line instead of the first 45")
    ap.add_argument("--dry", action="store_true", help="only load the model and report memory, no benchmark requests")
    ap.add_argument("--source", default="", help="a natural-text file to build prompts from (repeated); default: synthetic filler")
    ap.add_argument("--seed", type=int, default=1234, help="seed of the synthetic filler")
    ap.add_argument("--cache", action="store_true", help="keep each prompt in the server cache, so every depth only prefills its new suffix")
    ap.add_argument("server_args", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    args = a.server_args[1:] if a.server_args and a.server_args[0] == "--" else a.server_args
    depths = sorted({int(d) for d in a.depths.split(",") if d})

    port = free_port(a.port)
    cmd = [a.server, "-m", a.model, "--host", "127.0.0.1", "--port", str(port), "-np", "1"] + args
    log = []
    proc = start_server(cmd, log)

    t0 = time.time()
    try:
        while True:
            if proc.poll() is not None:
                print("\n".join(log[-25:]))
                raise SystemExit(f"server exited early with code {proc.returncode}")
            try:
                http(port, "/health", timeout=2)
                break
            except (OSError, urllib.error.URLError, TimeoutError):
                time.sleep(0.5)
        load_s = time.time() - t0
        sampler = Sampler(proc.pid)
        sampler.start()

        max_depth = max(depths or [0])
        if a.source:
            with open(a.source, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
            # About 4 characters per token: repeat the text enough times, then slice by token count.
            source_text = (text + "\n\n") * (max_depth * 5 // max(len(text), 1) + 2)
        else:
            source_text = filler_text(max_depth + 64, seed=a.seed)
        toks = http(port, "/tokenize", {"content": source_text, "add_special": False})["tokens"]
        results = []
        for d in ([] if a.dry else (depths or [0])):
            prompt = toks[:d] if d else http(port, "/tokenize", {"content": "Count slowly from one to five hundred:", "add_special": False})["tokens"]
            try:
                r = http(port, "/completion", {"prompt": prompt, "n_predict": a.gen, "temperature": 0.0, "cache_prompt": a.cache,
                                               "ignore_eos": True, "stream": False})
            except Exception:
                # A server that dies mid-request must not take its last words with it.
                time.sleep(1.0)
                print("\n".join(log[-30:]), flush=True)
                raise
            tm = r.get("timings", {})
            new_n = tm.get("prompt_n", 0) - tm.get("cached_n", 0)        # tokens this request really prefilled
            row = dict(depth=d, prompt_n=tm.get("prompt_n"), cached_n=tm.get("cached_n"), prompt_tps=round(1000.0 * tm.get("prompt_n", 0) / max(tm.get("prompt_ms", 1), 1e-6), 2),
                       new_tps=round(1000.0 * new_n / max(tm.get("prompt_ms", 1), 1e-6), 2),
                       gen_n=tm.get("predicted_n"),
                       decode_tps=round(1000.0 * tm.get("predicted_n", 0) / max(tm.get("predicted_ms", 1e-6), 1e-6), 2),
                       gen_head=" ".join((r.get("content") or "").split())[:110])
            results.append(row)
            print(f"  depth {d:>7}: prompt {row['prompt_n']} tok (cached {row['cached_n']}) @ {row['prompt_tps']:8.2f} tok/s | "
                  f"decode {row['gen_n']} tok @ {row['decode_tps']:6.2f} tok/s", flush=True)
            print(f"           generated: {row['gen_head']}", flush=True)
        sampler.stop.set()
        time.sleep(0.2)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=20)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        if a.log:
            with open(a.log, "w") as fh:
                fh.write("\n".join(log) + "\n")

    summary = dict(label=a.label, server=os.path.basename(os.path.dirname(os.path.abspath(a.server))),
                   source=("file:" + os.path.basename(a.source)) if a.source else f"filler seed {a.seed}",
                   server_args=" ".join(args), load_s=round(load_s, 1), results=results, peak=sampler.peak)
    print(json.dumps(summary))
    if a.append:
        with open(a.append, "a") as fh:
            fh.write(json.dumps(summary) + "\n")
    keys = [l for l in log if KEY.search(l) and "buffer type overridden" not in l]
    print(f"--- server key lines ({len(keys)} of {len(log)}) ---")
    for l in (keys if a.keep else keys[:45]):
        print("  " + l[:230])

if __name__ == "__main__":
    main()
