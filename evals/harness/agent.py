"""Run one headless agent in a clean directory and measure it."""
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

from .arms import stage

PREAMBLE = (
    "The files for one recorded user session are in the current directory. "
    "Use only those files. Give your final answer as your reply.\n\n"
)
# Read tools plus the shell bits an agent needs to look at a video (ffmpeg frame/audio extraction
# in the work dir). Compound commands are allowed only when every part is on this list. No network tools, no Edit/Write.
DEFAULT_TOOLS = "Read,Glob,Grep,Bash(ffmpeg *),Bash(ffprobe *),Bash(jq *),Bash(cat *),Bash(ls *),Bash(head *),Bash(tail *),Bash(wc *),Bash(file *),Bash(which *),Bash(mkdir *),Bash(cd *),Bash(find *),Bash(grep *),Bash(echo *)"


def claude_args(model: str, tools: str, max_budget: float | None) -> list[str]:
    args = ["--model", model, "--output-format", "stream-json", "--verbose",
            "--permission-mode", "dontAsk", "--allowedTools", tools,
            "--no-session-persistence", "--disable-slash-commands", "--strict-mcp-config"]
    if max_budget:
        args += ["--max-budget-usd", str(max_budget)]
    return args


def parse_stream(text: str) -> dict:
    """Pull answer, tokens, cost and tool calls out of claude's stream-json output."""
    tools: dict[str, int] = {}
    seen: set[str] = set()
    result = None
    for line in text.splitlines():
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        if ev.get("type") == "assistant":
            for block in (ev.get("message") or {}).get("content") or []:
                if block.get("type") == "tool_use" and block.get("id") not in seen:
                    seen.add(block.get("id"))
                    tools[block["name"]] = tools.get(block["name"], 0) + 1
        elif ev.get("type") == "result":
            result = ev
    out = {"tool_calls": sum(tools.values()), "tool_kinds": tools, "finished": False,
           "answer": "", "cost_usd": 0.0, "input_tokens": 0, "output_tokens": 0,
           "cache_read_tokens": 0, "cache_write_tokens": 0, "turns": 0, "api_ms": 0}
    if result:
        u = result.get("usage") or {}
        out.update(
            finished=(result.get("subtype") == "success" and not result.get("is_error")),
            answer=result.get("result") or "",
            cost_usd=float(result.get("total_cost_usd") or 0),
            input_tokens=u.get("input_tokens", 0), output_tokens=u.get("output_tokens", 0),
            cache_read_tokens=u.get("cache_read_input_tokens", 0),
            cache_write_tokens=u.get("cache_creation_input_tokens", 0),
            turns=result.get("num_turns", 0), api_ms=result.get("duration_ms", 0))
    return out


def run_agent(claude: str, bundle: Path, arm: str, prompt: str, extra_files: list[str],
              model: str, tools: str = DEFAULT_TOOLS, timeout: int = 900,
              max_budget: float | None = None) -> dict:
    with tempfile.TemporaryDirectory(prefix=f"telltale-eval-{arm}-") as tmp:
        work = Path(tmp)
        staged = stage(bundle, arm, work, extra_files)
        env = dict(os.environ, CLAUDE_CODE_DISABLE_AUTO_MEMORY="1")
        t0 = time.monotonic()
        timed_out = False
        try:
            p = subprocess.run([claude, "-p", PREAMBLE + prompt, *claude_args(model, tools, max_budget)],
                               cwd=work, env=env, capture_output=True, text=True, timeout=timeout)
            stdout, stderr, code = p.stdout, p.stderr, p.returncode
        except subprocess.TimeoutExpired as e:
            stdout = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
            stderr, code, timed_out = "timeout", -1, True
        wall = time.monotonic() - t0
    m = parse_stream(stdout)
    if timed_out:
        m["finished"] = False
    m.update(wall_s=round(wall, 2), exit_code=code, timed_out=timed_out, staged=staged, model=model,
             stderr=stderr[-2000:], raw=stdout)
    return m
