import json
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

EVALS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(EVALS))
from harness import agent, judge, arms  # noqa: E402
from harness.langfuse import Langfuse  # noqa: E402
import run as runmod  # noqa: E402
from stub import make_stub  # noqa: E402

FAKE = str(EVALS / "tests" / "fake_claude.py")


class Harness(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.cases = runmod.load_cases(None)
        make_stub(self.tmp / "bundles", self.cases)

    def run_cli(self, *extra):
        return subprocess.run([sys.executable, str(EVALS / "run.py"), "run", "--bundles", str(self.tmp / "bundles"),
                               "--out", str(self.tmp / "out"), "--claude", FAKE, "--run-id", "t", *extra],
                              capture_output=True, text=True)

    def test_arm_isolation(self):
        for arm, want in {"A": ["server.log.jsonl", "video.mp4"],
                          "B": ["ledger.jsonl", "manifest.json", "overlay.ass", "server.log.jsonl", "transcript.json", "video.mp4"],
                          "C": ["ledger.jsonl", "manifest.json", "overlay.ass", "server.log.jsonl", "transcript.json"]}.items():
            m = agent.run_agent(FAKE, self.tmp / "bundles" / "bug-repro", arm, "q", ["server.log.jsonl"], "x")
            self.assertEqual(m["staged"], want, arm)
            self.assertTrue(m["answer"].startswith("FILES: " + ",".join(want)), arm)

    def test_guide_staged_in_b_and_c_only(self):
        bundle = self.tmp / "bundles" / "walkthrough"
        (bundle / "README.md").write_text("guide")
        for arm, has in {"A": False, "B": True, "C": True}.items():
            m = agent.run_agent(FAKE, bundle, arm, "q", [], "x")
            self.assertEqual("README.md" in m["staged"], has, arm)
            self.assertNotIn("AGENT.md", m["staged"], arm)

    def test_metrics_parsed(self):
        m = agent.run_agent(FAKE, self.tmp / "bundles" / "walkthrough", "B", "q", [], "x")
        self.assertEqual((m["input_tokens"], m["output_tokens"], m["cache_read_tokens"], m["cache_write_tokens"]), (100, 50, 7, 9))
        self.assertEqual(m["tool_calls"], 2)  # the repeated tool_use id counts once
        self.assertEqual(m["tool_kinds"], {"Read": 1, "Bash": 1})
        self.assertTrue(m["finished"])
        self.assertEqual(m["cost_usd"], 0.05)

    def test_missing_file_is_an_error(self):
        (self.tmp / "bundles" / "walkthrough" / "video.mp4").unlink()
        with self.assertRaises(FileNotFoundError):
            agent.run_agent(FAKE, self.tmp / "bundles" / "walkthrough", "A", "q", [], "x")

    def test_end_to_end_report(self):
        p = self.run_cli("--runs", "2")
        self.assertEqual(p.returncode, 0, p.stderr)
        runs = list((self.tmp / "out" / "t").glob("*/*/*/result.json"))
        self.assertEqual(len(runs), 3 * 3 * 2)
        rep = (self.tmp / "out" / "t" / "report.md").read_text()
        self.assertIn("| bug-repro | A | 2 | 0.00 |", rep)  # video only: no ids, no facts
        self.assertIn("| bug-repro | B | 2 | 1.00 |", rep)
        self.assertIn("| walkthrough | C | 2 | 1.00 |", rep)
        self.assertIn("Names the emoji", rep)  # a missed fact is listed for arm A
        # resume: a second invocation does nothing new
        self.assertEqual(self.run_cli("--runs", "2").stdout.count(" #"), 0)

    def test_code_checks(self):
        b = self.tmp / "bundles" / "bug-repro"
        ok = judge.run_checks(self.cases["bug-repro"]["checks"], "req_stub0001 failed at 06:45:06 (Cmd-Z did nothing)", b)
        self.assertEqual([c["pass"] for c in ok], [True, True, True])
        bad = judge.run_checks(self.cases["bug-repro"]["checks"], "failed at 06:45:09, request abc", b)
        self.assertEqual([c["pass"] for c in bad], [False, False, False])
        iso = judge.run_check({"id": "t", "type": "log_timestamp", "log": "server.log.jsonl", "where": {"status": 422}}, "at 2026-12-17T06:45:04.2Z", b)
        self.assertTrue(iso["pass"], iso)
        self.assertFalse(judge.run_check({"id": "t", "type": "log_timestamp", "log": "server.log.jsonl", "where": {"status": 422}}, "at 2026-12-17T07:45:05Z", b)["pass"])

    def test_langfuse_payload(self):
        got = []

        class H(BaseHTTPRequestHandler):
            def do_POST(self):
                got.append((self.path, self.headers["authorization"], json.loads(self.rfile.read(int(self.headers["content-length"])))))
                self.send_response(207)
                self.end_headers()
                self.wfile.write(b"{}")

            def log_message(self, *a):
                pass

        srv = HTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.run_cli("--runs", "1", "--cases", "walkthrough", "--arms", "B")
        rec = json.loads(next((self.tmp / "out" / "t").glob("walkthrough/B/1/result.json")).read_text())
        Langfuse(f"http://127.0.0.1:{srv.server_port}", "pk", "sk").send(rec)
        srv.shutdown()
        path, auth, body = got[0]
        self.assertEqual(path, "/api/public/ingestion")
        self.assertTrue(auth.startswith("Basic "))
        types = [e["type"] for e in body["batch"]]
        self.assertEqual(types[0], "trace-create")
        names = {e["body"]["name"] for e in body["batch"] if e["type"] == "score-create"}
        self.assertTrue({"fact_score", "cost_usd", "wall_s", "tool_calls", "fact:step-share"} <= names)
        self.assertIsNone(Langfuse.from_env()) if not __import__("os").environ.get("LANGFUSE_PUBLIC_KEY") else None


if __name__ == "__main__":
    unittest.main()
