#!/usr/bin/env python3
"""Bundle-vs-video eval (TEL-26).

  python3 evals/run.py run    --bundles DIR [--arms A,B,C] [--cases ...] [--runs 3] [--model sonnet]
  python3 evals/run.py report RUN_ID [--write evals/reports/NAME.md]
  python3 evals/run.py stub   DIR            # make fake bundles to test the harness

DIR holds one bundle directory per case: DIR/<case-id>/{video.mp4,ledger.jsonl,transcript.json,...}.
A run resumes: re-running with the same --run-id only does what is missing."""
import argparse
import json
import sys
import time
from pathlib import Path

from harness import agent, judge, report
from harness.arms import ARMS, ARM_NAMES
from harness.langfuse import Langfuse

HERE = Path(__file__).resolve().parent
DEFAULT_RESULTS = Path.home() / "Library/Caches/telltale/evals/results"  # never in git: derived from screen recordings


def load_cases(only: list[str] | None) -> dict[str, dict]:
    cases = {}
    for d in sorted((HERE / "cases").iterdir()):
        if not (d / "rubric.json").is_file() or (only and d.name not in only):
            continue
        rub = json.loads((d / "rubric.json").read_text())
        rub["id"], rub["prompt"] = d.name, (d / "prompt.md").read_text().strip()
        rub.setdefault("extra_files", [])
        cases[d.name] = rub
    return cases


def do_run(a) -> int:
    cases = load_cases(a.cases.split(",") if a.cases else None)
    arms = a.arms.split(",")
    run_id = a.run_id or time.strftime("%Y%m%d-%H%M%S")
    out = Path(a.out) / run_id
    lf = Langfuse.from_env() if a.langfuse else None
    if a.langfuse and not lf:
        print("--langfuse given but LANGFUSE_PUBLIC_KEY / LANGFUSE_SECRET_KEY are not set; skipping Langfuse", file=sys.stderr)
    failures = 0
    for cid, case in cases.items():
        bundle = Path(a.bundles) / cid
        for arm in arms:
            for n in range(1, a.runs + 1):
                d = out / cid / arm / str(n)
                if (d / "result.json").is_file():
                    continue
                d.mkdir(parents=True, exist_ok=True)
                try:
                    if (d / "agent.json").is_file():
                        m = json.loads((d / "agent.json").read_text())
                    else:
                        m = agent.run_agent(a.claude, bundle, arm, case["prompt"], case["extra_files"], a.model,
                                            tools=a.tools, timeout=a.timeout, max_budget=a.max_budget)
                        (d / "stream.jsonl").write_text(m.pop("raw"))
                        (d / "agent.json").write_text(json.dumps(m, indent=1))
                        (d / "answer.md").write_text(m["answer"])
                    verdict = None if a.skip_judge else judge.judge_facts(a.claude, a.judge_model, case["prompt"], m["answer"], case["facts"])
                    checks = judge.run_checks(case.get("checks", []), m["answer"], bundle)
                except Exception as e:  # one bad run must not lose the others
                    failures += 1
                    print(f"{cid} {arm} #{n}: FAILED {type(e).__name__}: {e}", file=sys.stderr)
                    continue
                rec = {"run_id": run_id, "case": cid, "arm": arm, "n": n, "prompt": case["prompt"],
                       "metrics": m, "judge": verdict, "checks": checks}
                if lf:
                    try:
                        lf.send(rec)
                    except Exception as e:
                        print(f"langfuse: {e}", file=sys.stderr)
                (d / "result.json").write_text(json.dumps(rec, indent=1))
                hits = f"{sum(f['hit'] for f in verdict['facts'])}/{len(verdict['facts'])}" if verdict else "-"
                print(f"{cid} {arm} #{n}: facts {hits}, {m['wall_s']}s, ${m['cost_usd']:.3f}, {m['tool_calls']} tools, finished={m['finished']}")
    print(f"results: {out}")
    text = report.render(out, load_cases(None))
    (out / "report.md").write_text(text)
    print(text)
    return 1 if failures else 0


def do_report(a) -> int:
    d = Path(a.out) / a.run_id
    text = report.render(d, load_cases(None))
    if a.write:
        Path(a.write).write_text(text)
    print(text)
    return 0


def do_stub(a) -> int:
    from stub import make_stub
    make_stub(Path(a.dir), load_cases(None))
    print(f"stub bundles in {a.dir}")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--bundles", required=True)
    r.add_argument("--arms", default="A,B,C")
    r.add_argument("--cases")
    r.add_argument("--runs", type=int, default=3)
    r.add_argument("--model", default="sonnet")
    r.add_argument("--judge-model", default="sonnet")
    r.add_argument("--run-id")
    r.add_argument("--out", default=str(DEFAULT_RESULTS))
    r.add_argument("--claude", default="claude")
    r.add_argument("--timeout", type=int, default=900)
    r.add_argument("--max-budget", type=float, help="USD cap per agent run")
    r.add_argument("--tools", default=agent.DEFAULT_TOOLS, help="claude --allowedTools for the agent")
    r.add_argument("--skip-judge", action="store_true")
    r.add_argument("--langfuse", action="store_true")
    rp = sub.add_parser("report")
    rp.add_argument("run_id")
    rp.add_argument("--out", default=str(DEFAULT_RESULTS))
    rp.add_argument("--write")
    s = sub.add_parser("stub")
    s.add_argument("dir")
    a = p.parse_args()
    bad = [x for x in getattr(a, "arms", "A").split(",") if x not in ARMS]
    if bad:
        p.error(f"unknown arm {bad}; arms are {list(ARM_NAMES)}")
    return {"run": do_run, "report": do_report, "stub": do_stub}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
