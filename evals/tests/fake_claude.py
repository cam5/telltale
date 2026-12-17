#!/usr/bin/env python3
"""Stand-in for `claude -p` in harness tests. Agent mode (stream-json): the answer is built from
what is in the current directory, so a test can see what the arm was allowed to read.
Judge mode (--output-format json --tools ""): a fact is a hit when its id is in the answer."""
import json
import os
import re
import sys

args = sys.argv[1:]
prompt = args[args.index("-p") + 1]
if "--tools" in args:  # judge
    answer = re.search(r"<answer>\n(.*?)\n</answer>", prompt, re.S).group(1)
    ids = re.findall(r"^- ([\w-]+):", prompt.split("FACTS:")[1], re.M)
    verdict = {"facts": [{"id": i, "hit": f"[{i}]" in answer, "reason": "id present" if f"[{i}]" in answer else "id absent"} for i in ids]}
    print(json.dumps({"type": "result", "result": "```json\n" + json.dumps(verdict) + "\n```", "total_cost_usd": 0.001}))
    sys.exit(0)

files = sorted(os.listdir("."))
answer = "FILES: " + ",".join(files) + "\n"
if "ledger.jsonl" in files:
    for line in open("ledger.jsonl"):
        answer += json.loads(line)["text"] + "\n"
if "server.log.jsonl" in files:
    rec = json.loads(open("server.log.jsonl").readline())
    answer += f"log line {rec['request_id']} at {rec['ts']}. Cmd-Z. eggs. Cmd-K Cmd-Shift-S\n"
tool_id = "t1"
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": tool_id, "name": "Read", "input": {}}]}}))
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": tool_id, "name": "Read", "input": {}}, {"type": "tool_use", "id": "t2", "name": "Bash", "input": {}}]}}))
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": answer, "total_cost_usd": 0.05, "num_turns": 3,
                  "duration_ms": 1234, "usage": {"input_tokens": 100, "output_tokens": 50, "cache_read_input_tokens": 7, "cache_creation_input_tokens": 9}}))
