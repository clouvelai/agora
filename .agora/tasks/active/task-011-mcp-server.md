---
id: task-011
round: 4
branch: agent/mcp-server
worktree: ../agora-mcp
depends-on: task-010,task-002
verify: source .venv/bin/activate && pytest tests/test_mcp_server.py -v --tb=short
---

# Task 011 — Game MCP Server

## Objective
Implement `core/mcp_server/server.py` — a FastMCP server that wraps a
`GameEnvironment` and exposes all tools/resources over StreamableHTTP.
One server instance per match.

## Files to Create
- `core/mcp_server/server.py`
- `core/mcp_server/factory.py`

## Implementation Spec

```python
# core/mcp_server/server.py
from __future__ import annotations
import json
import asyncio
from fastmcp import FastMCP
from core.environments.base import GameEnvironment, ToolUnavailableError

def build_mcp_server(env: GameEnvironment, agent_id: str, match_id: str) -> FastMCP:
    """
    Build a FastMCP server for one agent's view of one match.
    Each agent gets their own server instance (different perspective on state).
    """
    mcp = FastMCP(f"agora-match-{match_id}-{agent_id}")

    # ── Dynamically register tools from env manifest ──────────────────────────
    for tool_def in env.get_tool_manifest():

        # Closure to capture tool_def and agent_id per iteration
        def make_handler(td, aid):
            async def handler(**kwargs) -> str:
                try:
                    result = env.handle_tool_call(td.name, kwargs, aid)
                    if result.is_error:
                        return json.dumps({"error": result.error_msg})
                    return json.dumps(result.content)
                except ToolUnavailableError as e:
                    return json.dumps({
                        "error": "tools_unavailable_during_simulation",
                        "tool": e.tool_name,
                        "available_in_seconds": e.available_in_seconds,
                    })
                except Exception as e:
                    return json.dumps({"error": str(e)})
            handler.__name__ = td.name
            handler.__doc__ = td.description
            return handler

        mcp.tool(name=tool_def.name, description=tool_def.description)(
            make_handler(tool_def, agent_id)
        )

    # ── Resources ─────────────────────────────────────────────────────────────
    @mcp.resource(f"/match/{match_id}/state")
    async def match_state() -> str:
        return env.get_resource(f"/match/{match_id}/state", agent_id)

    @mcp.resource(f"/match/{match_id}/terrain")
    async def match_terrain() -> str:
        return env.get_resource(f"/match/{match_id}/terrain", agent_id)

    @mcp.resource(f"/agent/{agent_id}/history")
    async def agent_history() -> str:
        return env.get_resource(f"/agent/{agent_id}/history", agent_id)

    @mcp.resource("/ruleset/current")
    async def ruleset() -> str:
        return env.get_resource("/ruleset/current", agent_id)

    # ── Prompt ────────────────────────────────────────────────────────────────
    @mcp.prompt("strategic_briefing")
    async def strategic_briefing() -> str:
        return env.get_evolution_prompt(agent_id)

    return mcp


# core/mcp_server/factory.py
from __future__ import annotations
import asyncio
import uuid
from contextlib import asynccontextmanager
from core.environments.koth.env import KothEnv
from core.mcp_server.server import build_mcp_server

class MatchMCPSession:
    """Manages the two MCP server instances for one match."""

    def __init__(self, match_id: str, agent_a_id: str, agent_b_id: str,
                 terrain_seed: int, round_count: int = 5, ep_budget: int = 50):
        self.match_id = match_id
        self.env = KothEnv(match_id, agent_a_id, agent_b_id,
                            terrain_seed, round_count, ep_budget)
        self.server_a = build_mcp_server(self.env, agent_a_id, match_id)
        self.server_b = build_mcp_server(self.env, agent_b_id, match_id)
        self.agent_a_id = agent_a_id
        self.agent_b_id = agent_b_id

    def get_server(self, agent_id: str):
        if agent_id == self.agent_a_id:
            return self.server_a
        if agent_id == self.agent_b_id:
            return self.server_b
        raise ValueError(f"Unknown agent: {agent_id}")
```

## Test File
`tests/test_mcp_server.py` — use MockEnvironment (from task-002), no PyBullet needed.
Cover:
- build_mcp_server creates FastMCP with correct name
- All tools from MockEnvironment manifest are registered
- Tool call during SIMULATION phase returns error JSON (not raises)
- get_character_genome tool returns valid JSON
- get_round_report tool returns JSON with expected keys
- commit_evolution tool returns {"committed": true}
- Resources are accessible (mock resource calls)
- strategic_briefing prompt returns non-empty string
- MatchMCPSession creates two distinct server instances

## Done When
```bash
source .venv/bin/activate && pytest tests/test_mcp_server.py -v --tb=short
```
2026-02-20T04:07:51Z — moved to active
