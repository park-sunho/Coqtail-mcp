# Coqtail-mcp

An [MCP](https://modelcontextprotocol.io) server that lets AI agents (Claude
Code, Codex, etc.) drive a live Rocq / Coq proof session: start a session,
step through a `.v` file, inspect the current goal and context, and fire
one-off queries like `Check`, `Print`, or `Search`.

Under the hood it talks to `coqidetop` / `coqtop` using the same XML protocol
that the [Coqtail](https://github.com/whonore/Coqtail) vim plugin uses. The
XML plumbing is not rewritten — three of Coqtail's Python modules are vendored
under `src/coqtail_mcp/coqtail_lib/` and driven by a thin session layer.
`xmlInterface.py` and `coqtail.py` remain verbatim; `coqtop.py` carries small
backend-lifecycle changes for bounded timeout and cancellation recovery.

## Why reuse Coqtail?

The hard parts — version-aware encoders/decoders (`XMLInterface84` through
`XMLInterface92`), framing, richpp parsing, sentence boundary detection
(including bullets, attributes, `lp:{{ }}` elpi blocks, nested comments) —
already work. This project only adds:

- a single-process-per-session wrapper (`RocqSession`)
- a session registry with thread-safe access
- a goal formatter that strips highlight tags for plain-text display
- a FastMCP server registering seven tools

## Tools

| Tool | What it does |
|------|--------------|
| `rocq_start`   | Spawn a `coqidetop` subprocess. Accepts either `file_path` or inline `content`. Returns the session id and startup stderr. |
| `rocq_close`   | Terminate a session's subprocess and forget it. |
| `rocq_step_to` | Advance or rewind so the session's state matches `(line, col)`. Optionally re-reads the original `file_path` from disk (`reload_from_file`), admits opaque proofs (`admit`), and caps each Rocq sentence with `step_timeout`. |
| `rocq_goals`   | Return the current proof goal and hypothesis context as a structured summary. Accepts optional `range`, `max_chars`, and `full_output_file` controls for large contexts. |
| `rocq_query`   | Run a non-state-changing query (`Check`, `Print`, `Search`, …). Accepts optional `max_chars`, `full_output_file`, and `query_timeout` controls. |
| `rocq_status`  | Report whether one session is started. |
| `rocq_list`    | List active session ids. |

All line and column numbers at the tool boundary are **1-indexed**.
For `rocq_step_to`, `line=-1` is an explicit EOF target; use it when
running through a whole buffer, including files that end with blank lines.

## Requirements

- Python ≥ 3.10
- `mcp` SDK (installed automatically via `pyproject.toml`)
- A working Rocq / Coq install on `$PATH`, or the path explicitly supplied via
  `coq_path` / `coq_prog` on `rocq_start`

## Install

```bash
cd Coqtail-mcp
pip install -e .
```

or with `uv`:

```bash
cd Coqtail-mcp
uv pip install -e .
```

This installs a `coqtail-mcp` command that runs the MCP server over stdio.

### Nix

Run `nix build` to build the package or `nix run` to start the server over
stdio. The server uses the Rocq/Coq installation on your `PATH` or the one
specified when starting a session.

Run `nix develop` for a shell with Python, the MCP SDK, pytest, and Rocq 9.2.
From the repository root, run `python -m pytest` to test the checkout or
`PYTHONPATH=src python -m coqtail_mcp` to start the server from the checkout.

Other flakes can use `packages.<system>.coqtail-mcp` directly or add
`overlays.default` to their nixpkgs overlays to get `pkgs.coqtail-mcp` built
with their package set.

## Claude Code configuration

Register the server with Claude Code by editing `~/.claude.json` (or the
project-scoped `.claude.json`):

```json
{
  "mcpServers": {
    "coqtail": {
      "command": "coqtail-mcp"
    }
  }
}
```

If you didn't install with `pip install -e .`, point at the module instead:

```json
{
  "mcpServers": {
    "coqtail": {
      "command": "python",
      "args": ["-m", "coqtail_mcp"],
      "env": {
        "PYTHONPATH": "/absolute/path/to/Coqtail-mcp/src"
      }
    }
  }
}
```

An example config lives at `examples/mcp_config.json`.

## Claude Code plugin (optional, recommended)

The repo also ships as a Claude Code plugin. Installing it gives you
two things on top of the raw MCP server:

1. The **skill** (`plugins/coqtail-mcp/skills/coqtail-mcp/`) — server
   lifecycle, position conventions, error envelopes, proof-craft
   recipes, subagent patterns.
2. Four **named subagents** (`plugins/coqtail-mcp/agents/`) —
   `proof-repair`, `admitted-filler-deep`, `axiom-auditor`,
   `proof-golfer` — that the main agent will reach for spontaneously
   when their use conditions match.

| Subagent | Model | Use when |
|----------|-------|----------|
| `coqtail-mcp:proof-repair` | opus | A tactic / sentence fails to step (type mismatch, unification, missing reference, syntax, …). Two-stage budget. Outputs a unified diff. |
| `coqtail-mcp:admitted-filler-deep` | opus | A stubborn `Admitted` resists 3+ candidate proofs, or needs a helper lemma / multi-step structuring. Plans before editing. |
| `coqtail-mcp:axiom-auditor` | opus | Verify proof hygiene before a checkpoint. Two modes: `audit` (read-only) and `eliminate`. |
| `coqtail-mcp:proof-golfer` | opus | Shorten / direct-ify proofs in a file that already type-checks end-to-end. |

### Install as a plugin

The repo doubles as a single-plugin Claude Code marketplace. Register
it once, then install the plugin from it:

```bash
claude plugin marketplace add /abs/path/to/Coqtail-mcp
claude plugin install coqtail-mcp@coqtail-mcp
```

Claude Code copies the plugin into a versioned cache at install time,
so edits in the source tree are not picked up automatically. After
changing files in `plugins/coqtail-mcp/`, refresh the cache with:

```bash
claude plugin marketplace update coqtail-mcp
claude plugin update coqtail-mcp@coqtail-mcp
```

(Or uninstall and re-install.) Restart Claude Code to pick up the new
version.

### Install just the skill (minimal setup)

If you don't want the named subagents, you can link only the skill
into your user-scope skills directory instead of installing the
plugin:

```bash
ln -s "$(pwd)/plugins/coqtail-mcp/skills/coqtail-mcp" \
      ~/.claude/skills/coqtail-mcp
```

or project-locally (inside the repo the agent is working on):

```bash
ln -s "/abs/path/to/Coqtail-mcp/plugins/coqtail-mcp/skills/coqtail-mcp" \
      .claude/skills/coqtail-mcp
```

Symlinks track the source tree live — no `claude plugin update`
needed — but you don't get the four named subagents, only the skill.

With either install, Claude will automatically follow server-specific
guidance (e.g. "leave `coq_prog` blank on Rocq ≥ 8.9") without you
having to prompt for it.

For project-level agent instructions, `examples/AGENTS_CLAUDE.md` contains
shared guidance for Codex (`AGENTS.md`) and Claude (`CLAUDE.md`). Run
`examples/link-agent-docs.sh /path/to/project` to create both symlinks in a
target project.

## Example session (pseudocode for the agent)

```
rocq_start(session_id="demo", file_path="demo.v")
# → { ok: true, session_id: "demo" }

rocq_step_to(session_id="demo", line=6)
# → { ok: true, success: true, endpoint: [6, 7] }

rocq_goals(session_id="demo")
# → {
#     ok: true,
#     summary: { in_proof: true, fg: [...], ... }
#   }

rocq_goals(session_id="demo", range=[-5, -1])
# → returns only the last five hypotheses in each focused goal, plus
#   hypothesis_count so agents can tell more hypotheses existed.

rocq_goals(session_id="demo", range=[-5, -1], max_chars=500)
# → every string value in the goal summary is capped at 500 characters.

rocq_goals(session_id="demo", range=[-5, -1], max_chars=500,
           full_output_file="/tmp/demo-goals.json")
# → response stays capped/ranged, while the file receives the full JSON
#   tool payload before range/max_chars are applied.

rocq_step_to(session_id="demo", line=-1, step_timeout=60)
# → each individual Rocq sentence may run for up to 60 seconds.

rocq_query(session_id="demo", query="Check nat")
# → { ok: true, success: true, message: "nat : Set" }

rocq_query(session_id="demo", query="Search (_ + 0 = _).", max_chars=1000)
# → message is capped at 1000 characters.

rocq_query(session_id="demo", query="Search (_ + 0 = _).", query_timeout=60)
# → the query may run for up to 60 seconds.

rocq_query(session_id="demo", query="Search (_ + 0 = _).", max_chars=1000,
           full_output_file="/tmp/demo-query.json")
# → response message is capped, while the file receives the full JSON
#   tool payload before max_chars is applied.

rocq_close(session_id="demo")
```

Optional response fields such as `startup_stderr`, `stderr`, `error`, and
`error_range` are omitted when they would be empty or `null`. Goal `name` is
omitted for unnamed goals.
If a tool call itself is rejected, the response includes `{ ok: false }` plus
a brief `error` string with the reason.
For `rocq_step_to`, `step_timeout` is a per-sentence progress timeout, not a
whole-file timeout. The default is 30 seconds, configurable globally with the
`COQTAIL_MCP_STEP_TIMEOUT` environment variable or per call with
`step_timeout`; pass `0` to disable it. If the timeout fires, the server sends
Rocq an interrupt and returns `ok: true`, `success: false`,
`timed_out: true`, the `timeout_seconds` used, and the current `endpoint`.
Retry the same `rocq_step_to` call to check for progress: if the endpoint
advances, continue; if it stays fixed, inspect the next sentence or use a
larger `step_timeout`. If the timed-out sentence is `Qed.`, `Defined.`, or
`Admitted.`, prefer a larger timeout or `step_timeout=0`; proof closing often
takes a long time and is less likely to be an infinite tactic loop.
For `rocq_query`, `query_timeout` caps one query. The default is 30 seconds,
configurable globally with `COQTAIL_MCP_QUERY_TIMEOUT` or per call with
`query_timeout`; pass `0` to disable it. A query timeout returns
`timed_out: true` and does not advance the session state.
After startup, operations that can wait on Rocq run off the MCP event loop, so
lifecycle tools remain responsive while a tactic is running. Cancelling a
step, goals, or query call removes the affected session and terminates its
backend. If Rocq ignores a timeout interrupt, the backend is force-terminated
and the session reports `started: false` instead of retaining its lock.
For `rocq_goals` and `rocq_query`, `max_chars` is a positive integer that caps
each emitted string value independently. Truncated strings end with `...`,
with the suffix included inside the character limit.
For large goal states or queries, pass `full_output_file` to write the complete
tool payload as UTF-8 JSON. The file copy is generated before `range` or
`max_chars` are applied, and the response includes
`full_output_written_to` with the resolved file path when the write succeeds.

For `file_path` sessions, `rocq_start` automatically detects project settings.
The default `build_system="prefer-coqproject"` uses `_CoqProject` or
`_RocqProject` flags when found, otherwise it falls back to Dune. Project-file
search first checks `.` and `./theories` relative to the current working
directory, then searches upward from the file path. Use `build_system="dune"`
or `"coqproject"` to force the selection, and pass `extra_args` for final
overrides.

## Project layout

```
Coqtail-mcp/
├── src/coqtail_mcp/
│   ├── __init__.py          # sys.path shim so vendored modules resolve
│   ├── __main__.py          # `python -m coqtail_mcp`
│   ├── server.py            # FastMCP server + tool definitions
│   ├── session.py           # RocqSession + SessionRegistry
│   ├── project.py           # _CoqProject / Dune discovery
│   ├── formatting.py        # Goals → plain text / structured summary
│   └── coqtail_lib/         # vendored Coqtail protocol modules
│       ├── xmlInterface.py
│       ├── coqtop.py
│       └── coqtail.py
├── tests/
│   ├── test_project.py      # project discovery/parser tests
│   └── test_session.py      # offline + live smoke tests
├── examples/
│   ├── demo.v               # sample Coq file used by tests
│   ├── mcp_config.json      # sample Claude Code config
│   ├── AGENTS_CLAUDE.md     # shared agent instructions for Codex/Claude
│   └── link-agent-docs.sh   # links AGENTS.md and CLAUDE.md into a project
├── .claude-plugin/
│   └── marketplace.json     # marketplace manifest (single-plugin)
├── plugins/
│   └── coqtail-mcp/
│       ├── .claude-plugin/
│       │   └── plugin.json  # plugin manifest
│       ├── skills/
│       │   └── coqtail-mcp/ # Claude Code skill for this server
│       │       ├── SKILL.md
│       │       └── references/
│       └── agents/          # four named subagents
│           ├── proof-repair.md
│           ├── admitted-filler-deep.md
│           ├── axiom-auditor.md
│           └── proof-golfer.md
├── pyproject.toml
├── LICENSE
└── README.md
```

## Running the smoke tests

Offline tests (buffer parsing, registry) run without Rocq:

```bash
python -m pytest tests/ -k "offline"
```

Live tests spawn a real Rocq process and require `coqtop`/`coqidetop` or
`rocq` on `$PATH`:

```bash
python -m pytest tests/
# or to point at a specific opam switch:
COQ_PATH=/home/you/.opam/my-switch/bin python -m pytest tests/
```

## Credits

The XML-protocol client is Coqtail
([whonore/Coqtail](https://github.com/whonore/Coqtail), MIT). See `LICENSE`
for attribution.

The Claude Code skill (`plugins/coqtail-mcp/skills/coqtail-mcp/`) and the
four named subagents (`plugins/coqtail-mcp/agents/`) are adapted from
[LLM4Rocq/rocq-skills](https://github.com/LLM4Rocq/rocq-skills)
(Apache-2.0). The original is built around a different MCP server with
parallel tactic testing and per-state backtracking; this fork retargets
the same workflows at coqtail-mcp's serial, file-as-source-of-truth
primitives (`rocq_step_to` + `reload_from_file` in place of `rocq_check`
+ `rocq_step_multi`, interactive `step_to(line=-1)` in place of
`rocq_compile`) and renames the agents under the `coqtail-mcp:`
namespace. See `LICENSE` for attribution.
