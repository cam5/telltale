"""Markdown report: case x arm table, then the missed facts with the judge's reasons."""
import json
from pathlib import Path
from statistics import mean, median

from .arms import ARM_NAMES


def load_runs(run_dir: Path) -> list[dict]:
    return [json.loads(p.read_text()) for p in sorted(run_dir.glob("*/*/*/result.json"))]


def _fmt(x, nd=2):
    return f"{x:.{nd}f}"


def render(run_dir: Path, rubrics: dict[str, dict]) -> str:
    runs = load_runs(run_dir)
    cases = sorted({r["case"] for r in runs})
    arms = sorted({r["arm"] for r in runs})
    models = sorted({r["metrics"]["model"] for r in runs})
    out = [f"# Bundle vs video eval: {run_dir.name}", "",
           f"Agent model: {', '.join(models)}. Arms: " + "; ".join(f"{a} = {ARM_NAMES[a]}" for a in arms) + ".",
           f"Runs: {len(runs)}. Fact score = judge facts hit / facts; checks = code checks passed / checks. "
           "Tokens are input + output (cache reads and writes excluded; see result.json). Wall time is the median.", "",
           "| case | arm | runs | fact score | checks | wall s | tokens | cost $ | tool calls | finished |",
           "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
    cell = {}
    for c in cases:
        for a in arms:
            rs = [r for r in runs if r["case"] == c and r["arm"] == a]
            if not rs:
                continue
            cell[c, a] = rs
            fs = [sum(f["hit"] for f in r["judge"]["facts"]) / len(r["judge"]["facts"]) for r in rs if r.get("judge") and r["judge"]["facts"]]
            cs = [sum(k["pass"] for k in r["checks"]) / len(r["checks"]) for r in rs if r["checks"]]
            ms = [r["metrics"] for r in rs]
            out.append("| {} | {} | {} | {} | {} | {} | {:.0f} | {} | {} | {}/{} |".format(
                c, a, len(rs), _fmt(mean(fs)) if fs else "-", _fmt(mean(cs)) if cs else "-",
                _fmt(median(m["wall_s"] for m in ms), 1), mean(m["input_tokens"] + m["output_tokens"] for m in ms),
                _fmt(mean(m["cost_usd"] for m in ms), 3), _fmt(mean(m["tool_calls"] for m in ms), 1),
                sum(m["finished"] for m in ms), len(ms)))
    out += ["", "## What each arm missed", ""]
    for c in cases:
        rubric = rubrics.get(c, {})
        out.append(f"### {c}")
        for a in arms:
            rs = cell.get((c, a))
            if not rs:
                continue
            judged = [r for r in rs if r.get("judge")]
            lines = []
            for f in rubric.get("facts", []):
                results = [next((x for x in r["judge"]["facts"] if x["id"] == f["id"]), None) for r in judged]
                results = [x for x in results if x]
                hits = sum(x["hit"] for x in results)
                if results and hits < len(results):
                    why = next(x["reason"] for x in results if not x["hit"])
                    lines.append(f"- {f['text']}: {hits}/{len(results)}. {why}")
            for k in rubric.get("checks", []):
                results = [x for r in rs for x in r["checks"] if x["id"] == k["id"]]
                hits = sum(x["pass"] for x in results)
                if results and hits < len(results):
                    detail = next(x["detail"] for x in results if not x["pass"])
                    lines.append(f"- check `{k['id']}`: {hits}/{len(results)}. {detail}".rstrip(". "))
            out.append(f"**{a}, {ARM_NAMES[a]}**" + (":" if lines else ": nothing missed."))
            out += lines
        out.append("")
    return "\n".join(out) + "\n"
