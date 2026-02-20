# AGORA — Claude Code Project Instructions

This file is read automatically by all Claude Code sessions in this repo.

## What This Project Is
AGORA is an agent evaluation framework. Agents compete by evolving a physical
character in a MuJoCo-style King of the Hill physics simulation. See AGORA_MVP_PRD.docx
for full spec.

## Critical Context
- **You are likely a worker agent** running in a git worktree (`../agora-<name>/`)
- **Read your task file first**: `.current_task.md` in your working directory
- **Read build state**: `AGORA_BUILD_STATE.md` — what currently exists and passes tests
- **Do not touch files outside your task scope** — other agents own other modules
- **Always run verification before marking complete**

## Project Structure
```
core/environments/koth/     ← physics game (agent/physics branch)
core/environments/base.py   ← GameEnvironment Protocol
core/mcp_server/            ← MCP server wrapper (agent/mcp-server branch)
core/orchestrator/          ← match lifecycle (agent/orchestrator branch)
api/                        ← FastAPI REST layer
discord_bot/                ← Discord integration (agent/discord branch)
frontend/                   ← React spectator UI (agent/frontend branch)
reference_agent/            ← Example agent implementation
tests/                      ← pytest suite
```

## Tech Stack
- Python 3.11+ with FastAPI, Pydantic v2, FastMCP
- PyBullet for physics (pip install pybullet)
- Supabase for persistence (supabase-py client)
- discord.py for Discord bot
- pytest + pytest-asyncio for tests

## Conventions
- All models use Pydantic v2 (`model_config`, `model_validate`, etc.)
- Async-first: use `async def` for all IO-bound functions
- Imports: absolute from project root (`from core.environments.base import ...`)
- Type hints everywhere
- Docstrings on all public functions

## Running Tests
```bash
source .venv/bin/activate
pytest tests/ -v --tb=short
```

## Completing a Task
1. Run verification commands from your task file — they must pass
2. `git add -A && git commit -m "feat: <short description>"`
3. Copy your task file to the main repo's review dir:
   `cp .current_task.md <main-repo>/.agora/tasks/review/<task-filename>`
4. Append `COMPLETE: <timestamp>` to the copied file

## If You Hit a Blocker
Write to `<main-repo>/.agora/logs/<your-branch-suffix>.log`:
```
BLOCKED: <timestamp>
Task: <task filename>  
Issue: <specific description of blocker>
Attempted: <what you tried>
```
Then stop. The orchestrator will handle it.
