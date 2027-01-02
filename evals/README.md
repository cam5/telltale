# Evals

Measures what the Telltale bundle buys an agent compared with a bare screen recording (TEL-26).

- `pantry/`: the throwaway demo app the three cases are recorded against.
- `cases/<id>/`: `prompt.md` (identical for every arm) and `rubric.json` (yes/no `facts` for the LLM
  judge, `checks` done by code, optional `extra_files` such as the app's server log, which every arm gets).
- `harness/`, `run.py`: the runner, judge, report and optional Langfuse output.
- `stub.py`: fake bundles to test the harness before real recordings exist.

## Arms

| arm | files the agent gets |
| --- | --- |
| A | `video.mp4` only (its audio track included) |
| B | `video.mp4`, `ledger.jsonl`, `transcript.json`, plus `overlay.ass`, `manifest.json`, `README.md` (the bundle guide) when present |
| C | B without `video.mp4` |

Each run copies only those files into a fresh temp dir and starts `claude -p` there with a read-only
tool list (Read, Glob, Grep, ffmpeg/ffprobe, a few shell reads; change with `--tools`), user settings
and memory switched off, no MCP. `README.md` is the guide shipped in the bundle. To hill-climb it, edit the bundle's `README.md` and
re-run arm C; the shipped source is `docs/bundle-readme.md`, so copy a version that works back there. Arm A has no speech-to-text, so it only hears the audio if it can
transcribe it itself: that is part of what is measured.

## Recording the cases

1. Start the app: `node evals/pantry/server.js` (Node 20+, no install step), open http://localhost:4173.
   The server log (JSON lines, one line per request, the planted 422 included) is `evals/pantry/pantry.log.jsonl`.
2. Record each script with Telltale. Put each session in `<bundles>/<case-id>/` (`feature-proposal`,
   `bug-repro`, `walkthrough`) and, for `bug-repro`, copy the app's log there as `server.log.jsonl`.
3. Recordings never go in git (the repository is mirrored publicly).

## Run

```
python3 evals/run.py run --bundles ~/Movies/Telltale/evals            # 3 cases x arms A,B,C x 3 runs, Sonnet
python3 evals/run.py run --bundles DIR --arms A,B --cases bug-repro --runs 1 --model haiku
python3 evals/run.py report <run-id> --write evals/reports/<name>.md
python3 -m unittest discover -s evals/tests                            # harness tests, no API calls
python3 evals/run.py stub /tmp/stub                                    # fake bundles for a dry run
```

Results go to `~/Library/Caches/telltale/evals/results/<run-id>/<case>/<arm>/<n>/` (answer, raw stream,
metrics, judge verdict), outside the repo because they derive from screen recordings. Re-running with the
same `--run-id` does only what is missing. Metrics per run: wall time, input/output/cache tokens, cost,
tool calls by kind, finished. The judge (`--judge-model`, default Sonnet) never sees the arm.

## Langfuse

`--langfuse` sends one trace per run, with the metrics and fact/check scores as Langfuse scores, when
`LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` and `LANGFUSE_HOST` (default `https://cloud.langfuse.com`)
are set. Without them it prints a notice and carries on. The payload is tested against a local fake server only.
