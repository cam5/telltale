"""Optional Langfuse output over its public ingestion API (stdlib only).

Enabled only when LANGFUSE_PUBLIC_KEY and LANGFUSE_SECRET_KEY are set (host from
LANGFUSE_HOST or LANGFUSE_BASE_URL, default https://cloud.langfuse.com) and --langfuse is
passed. One trace per run, with the numbers as scores."""
import base64
import json
import os
import urllib.request
import uuid
from datetime import datetime, timezone


def _now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


class Langfuse:
    def __init__(self, host: str, public: str, secret: str):
        self.host = host.rstrip("/")
        self.auth = "Basic " + base64.b64encode(f"{public}:{secret}".encode()).decode()

    @classmethod
    def from_env(cls):
        pub, sec = os.environ.get("LANGFUSE_PUBLIC_KEY"), os.environ.get("LANGFUSE_SECRET_KEY")
        if not (pub and sec):
            return None
        host = os.environ.get("LANGFUSE_HOST") or os.environ.get("LANGFUSE_BASE_URL") or "https://cloud.langfuse.com"
        return cls(host, pub, sec)

    def events_for(self, rec: dict) -> list[dict]:
        """rec: one finished run (see run.py): case, arm, n, run_id, prompt, metrics, judge, checks."""
        trace_id = str(uuid.uuid4())
        m = rec["metrics"]
        ev = [{"id": str(uuid.uuid4()), "type": "trace-create", "timestamp": _now(), "body": {
            "id": trace_id, "name": f"telltale-eval/{rec['case']}", "sessionId": rec["run_id"],
            "input": rec["prompt"], "output": m["answer"], "tags": [f"arm:{rec['arm']}", f"case:{rec['case']}", f"model:{m['model']}"],
            "metadata": {"arm": rec["arm"], "run": rec["n"], "tool_kinds": m["tool_kinds"], "staged": m["staged"]}}}]
        facts = rec["judge"]["facts"] if rec.get("judge") else []
        scores = {
            "wall_s": m["wall_s"], "cost_usd": m["cost_usd"], "input_tokens": m["input_tokens"],
            "output_tokens": m["output_tokens"], "tool_calls": m["tool_calls"], "finished": 1.0 if m["finished"] else 0.0,
        }
        if facts:
            scores["fact_score"] = sum(f["hit"] for f in facts) / len(facts)
        if rec["checks"]:
            scores["code_check_score"] = sum(c["pass"] for c in rec["checks"]) / len(rec["checks"])
        for name, value in scores.items():
            ev.append({"id": str(uuid.uuid4()), "type": "score-create", "timestamp": _now(), "body": {
                "id": str(uuid.uuid4()), "traceId": trace_id, "name": name, "value": float(value), "dataType": "NUMERIC"}})
        for f in facts:
            ev.append({"id": str(uuid.uuid4()), "type": "score-create", "timestamp": _now(), "body": {
                "id": str(uuid.uuid4()), "traceId": trace_id, "name": f"fact:{f['id']}", "value": 1.0 if f["hit"] else 0.0,
                "dataType": "NUMERIC", "comment": f["reason"]}})
        return ev

    def send(self, rec: dict) -> None:
        body = json.dumps({"batch": self.events_for(rec)}).encode()
        req = urllib.request.Request(f"{self.host}/api/public/ingestion", data=body, method="POST",
                                     headers={"content-type": "application/json", "authorization": self.auth})
        with urllib.request.urlopen(req, timeout=30) as r:
            r.read()
