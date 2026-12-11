#!/usr/bin/env python3
"""Print GGUF metadata and a size breakdown. Read-only, stdlib only.

Usage: python3 -I gguf_info.py <model.gguf> [--tensors] [--no-kv]

Bytes-per-weight come from ggml block layouts at llama.cpp commit ca123ba76.
"""
import struct, sys, collections

FMT = {0:'B',1:'b',2:'H',3:'h',4:'I',5:'i',6:'f',7:'B',8:'s',9:'[]',10:'Q',11:'q',12:'d'}

# ggml_type id -> (name, bytes per weight)
TYPES = {
    0: ('F32', 4.0), 1: ('F16', 2.0), 2: ('Q4_0', 18/32), 6: ('Q5_0', 3.5/8), 7: ('Q5_1', 4.5/8),
    8: ('Q8_0', 34/32), 10: ('Q2_K', 84/256), 11: ('Q3_K', 110/256), 12: ('Q4_K', 144/256),
    13: ('Q5_K', 176/256), 14: ('Q6_K', 210/256), 16: ('IQ2_XXS', 66/256), 17: ('IQ2_XS', 74/256),
    18: ('IQ3_XXS', 98/256), 19: ('IQ1_S', 50/256), 20: ('IQ4_NL', 18/32), 21: ('IQ3_S', 110/256),
    22: ('IQ2_S', 82/256), 23: ('IQ4_XS', 136/256), 29: ('IQ1_M', 56/256), 30: ('BF16', 2.0),
    34: ('TQ1_0', 54/256), 35: ('TQ2_0', 66/256), 39: ('MXFP4', 1.0), 40: ('NVFP4', 8.5/16),
    41: ('Q1_0', 18/128), 42: ('Q2_0', 18/64), 43: ('F8_E4M3', 1.0),
}

def rd(f, fmt):
    return struct.unpack('<'+fmt, f.read(struct.calcsize('<'+fmt)))[0]

def rstr(f):
    return f.read(rd(f,'Q')).decode('utf-8','replace')

def rval(f, t):
    if t == 8: return rstr(f)
    if t == 9:
        et = rd(f,'I'); n = rd(f,'Q')
        return [rval(f, et) for _ in range(n)]
    return rd(f, FMT[t])

def mib(b):
    return f'{b/1048576:9.1f} MiB'

def main():
    path = sys.argv[1]
    show_tensors = '--tensors' in sys.argv
    with open(path, 'rb') as f:
        assert f.read(4) == b'GGUF', 'not a GGUF'
        ver = rd(f,'I'); nt = rd(f,'Q'); nkv = rd(f,'Q')
        print(f'version={ver} tensors={nt} kv={nkv}')
        kv = {}
        for _ in range(nkv):
            k = rstr(f); t = rd(f,'I'); kv[k] = rval(f, t)
        if '--no-kv' not in sys.argv:
            for k, v in kv.items():
                if k.startswith('tokenizer.ggml.tokens') or k.startswith('tokenizer.ggml.token_type') \
                        or k.startswith('tokenizer.ggml.merges') or k.startswith('tokenizer.chat_template'):
                    v = f'<{len(v)} items>' if hasattr(v, '__len__') else v
                s = repr(v)
                if len(s) > 260: s = s[:260] + '...'
                print(f'  {k} = {s}')
        infos = []
        for _ in range(nt):
            name = rstr(f); nd = rd(f,'I')
            dims = [rd(f,'Q') for _ in range(nd)]
            ty = rd(f,'I'); off = rd(f,'Q')
            infos.append((name, dims, ty, off))
        align = kv.get('general.alignment', 32)
        pos = f.tell(); pos += (align - pos % align) % align
        print(f'data section starts at byte {pos}')

        def nbytes(dims, ty):
            n = 1
            for d in dims: n *= d
            return n * TYPES.get(ty, ('?', 0))[1]

        print('\nBytes by quant type:')
        by_type = collections.Counter()
        for name, dims, ty, off in infos:
            by_type[ty] += nbytes(dims, ty)
        for ty, b in sorted(by_type.items(), key=lambda kv: -kv[1]):
            print(f'  {mib(b)}  {TYPES.get(ty, ("?",))[0]}')

        print('\nBytes by tensor kind (all layers):')
        groups = collections.OrderedDict()
        per_layer_experts = collections.OrderedDict()
        for name, dims, ty, off in infos:
            parts = name.split('.')
            key = '.'.join(p if not p.isdigit() else 'N' for p in parts)
            groups[key] = groups.get(key, 0) + nbytes(dims, ty)
            if 'exps' in name:
                per_layer_experts[int(parts[1])] = per_layer_experts.get(int(parts[1]), 0) + nbytes(dims, ty)
        for key, b in sorted(groups.items(), key=lambda kv: -kv[1]):
            print(f'  {mib(b)}  {key}')

        n_exp = kv.get([k for k in kv if k.endswith('expert_count')][0])
        if per_layer_experts:
            print(f'\nExpert weights per physical layer, {n_exp} experts each:')
            for il in sorted(per_layer_experts):
                b = per_layer_experts[il]
                print(f'  layer {il:2d}: {mib(b)}  -> {b/n_exp/1024:7.1f} KiB per expert')

        total = sum(by_type.values())
        experts = sum(per_layer_experts.values())
        embd = sum(nbytes(d, t) for n, d, t, o in infos if n in ('token_embd.weight', 'output.weight'))
        print(f'\nTotal {mib(total)} | experts {mib(experts)} | embd+head {mib(embd)} | dense other {mib(total-experts-embd)}')

        if show_tensors:
            print('\nTensors:')
            for name, dims, ty, off in infos:
                print(f'  {name:46s} {str(dims):22s} {TYPES.get(ty, ("?",))[0]:8s} {nbytes(dims, ty)/1048576:9.2f} MiB')

main()
