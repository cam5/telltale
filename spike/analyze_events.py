"""THROWAWAY (TEL-2). Error of each recorder's event time against the poster's pre-post clock readings, matched by (x,y).
usage: python analyze_events.py <post.jsonl> <swift-listen.jsonl> <oa.jsonl>"""
import json, sys, statistics as st
L = lambda p: [json.loads(l) for l in open(p)]
post = {(r["x"], r["y"]): r for r in L(sys.argv[1])}
def rep(name, errs):
    errs = sorted(errs)
    if not errs: print(name, "no matched events"); return
    print(f"{name}: n={len(errs)}/{len(post)} median={st.median(errs):.3f} p95={errs[int(.95*(len(errs)-1))]:.3f} max={errs[-1]:.3f} ms (signed, recorded minus posted; abs shown by max of |e|={max(map(abs,errs)):.3f})")
sw = [(r, post.get((r["x"], r["y"]))) for r in L(sys.argv[2])]
rep("swift event.timestamp (kernel stamp)", [(r["ev_ns"] - p["mach_ns"]) / 1e6 for r, p in sw if p])
rep("swift callback mach clock",            [(r["cb_ns"] - p["mach_ns"]) / 1e6 for r, p in sw if p])
oa = [(r, post.get((r["x"], r["y"]))) for r in L(sys.argv[3])]
rep("openadapt event.timestamp (wall clock)", [(r["t"] * 1000 - p["wall_ms"]) for r, p in oa if p])
