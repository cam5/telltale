"""Score an answer: yes/no facts by an LLM judge, exact details by code."""
import json
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path

JUDGE_PROMPT = """You are grading an answer against a list of facts. For each fact decide strictly whether the answer states it or clearly implies it. Do not give credit for a fact the answer only hedges on, contradicts, or lists as one of several guesses. If the answer says the opposite of a "NOT" fact, it misses it.

QUESTION ASKED:
{question}

ANSWER TO GRADE:
<answer>
{answer}
</answer>

FACTS:
{facts}

Reply with JSON only, no prose, in this shape:
{{"facts": [{{"id": "<fact id>", "hit": true|false, "reason": "<one short line>"}}]}}"""


def judge_facts(claude: str, model: str, question: str, answer: str, facts: list[dict]) -> dict:
    facts_txt = "\n".join(f"- {f['id']}: {f['text']}" for f in facts)
    prompt = JUDGE_PROMPT.format(question=question, answer=answer or "(no answer)", facts=facts_txt)
    p = subprocess.run([claude, "-p", prompt, "--model", model, "--output-format", "json", "--tools", "",
                        "--no-session-persistence", "--disable-slash-commands", "--strict-mcp-config"],
                       capture_output=True, text=True, timeout=300)
    cost = 0.0
    try:
        env = json.loads(p.stdout)
        if isinstance(env, list):  # some versions print the whole event array
            env = next((e for e in reversed(env) if e.get("type") == "result"), {})
        cost = float(env.get("total_cost_usd") or 0)
        text = env.get("result") or ""
    except ValueError:
        text = p.stdout
    verdict = _extract_json(text)
    by_id = {r.get("id"): r for r in (verdict or {}).get("facts", [])}
    out = []
    for f in facts:
        r = by_id.get(f["id"])
        out.append({"id": f["id"], "hit": bool(r and r.get("hit") is True),
                    "reason": (r or {}).get("reason", "judge gave no verdict for this fact")})
    return {"facts": out, "judge_cost_usd": cost, "judge_model": model, "parsed": verdict is not None}


def _extract_json(text: str):
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(0))
    except ValueError:
        return None


# ---- code checks -------------------------------------------------------------------------

ISO = re.compile(r"\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d)?")
CLOCK = re.compile(r"(?<![\d:])(\d{1,2}):(\d\d):(\d\d)(?:\.(\d+))?(?![\d:])")


def _log_line(bundle: Path, check: dict) -> dict | None:
    for line in (bundle / check["log"]).read_text().splitlines():
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if all(rec.get(k) == v for k, v in check.get("where", {}).items()):
            return rec
    return None


def _iso_candidates(s: str) -> list[float]:
    """Epoch seconds an ISO string could mean. No zone given: try UTC and this machine's zone."""
    s = s.replace(" ", "T")
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        d = datetime.fromisoformat(s)
    except ValueError:
        return []
    if d.tzinfo:
        return [d.timestamp()]
    return [d.replace(tzinfo=timezone.utc).timestamp(), d.timestamp()]


def _tod(epoch: float, local: bool) -> float:
    d = datetime.fromtimestamp(epoch) if local else datetime.fromtimestamp(epoch, timezone.utc)
    return d.hour * 3600 + d.minute * 60 + d.second + d.microsecond / 1e6


def run_check(check: dict, answer: str, bundle: Path) -> dict:
    kind, ok, detail = check["type"], False, ""
    if kind == "regex":
        ok = re.search(check["pattern"], answer, re.I) is not None
    elif kind == "all_regex":
        ok = all(re.search(p, answer, re.I) for p in check["patterns"])
    elif kind == "log_request_id":
        rec = _log_line(bundle, check)
        detail = f"expected {rec['request_id']}" if rec else "no matching log line in bundle"
        ok = bool(rec) and rec["request_id"] in answer
    elif kind == "log_timestamp":
        rec = _log_line(bundle, check)
        if not rec:
            detail = "no matching log line in bundle"
        else:
            want, tol = rec["t_epoch_ms"] / 1000, check.get("within_s", 2)
            best = None
            for s in ISO.findall(answer):
                for e in _iso_candidates(s):
                    best = min(best, abs(e - want)) if best is not None else abs(e - want)
            for h, m, s, frac in CLOCK.findall(answer):
                t = int(h) * 3600 + int(m) * 60 + int(s) + (float("0." + frac) if frac else 0)
                for local in (False, True):
                    diff = abs(t - _tod(want, local))
                    diff = min(diff, 86400 - diff)
                    best = diff if best is None else min(best, diff)
            ok = best is not None and best <= tol
            detail = f"expected {rec['ts']} +-{tol}s; closest in answer: " + ("none" if best is None else f"{best:.1f}s off")
    else:
        raise ValueError(f"unknown check type {kind}")
    return {"id": check["id"], "pass": ok, "detail": detail}


def run_checks(checks: list[dict], answer: str, bundle: Path) -> list[dict]:
    return [run_check(c, answer, bundle) for c in checks]
