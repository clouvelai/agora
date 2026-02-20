---
id: task-008
round: 2
branch: agent/frontend
worktree: ../agora-frontend
depends-on: task-004
verify: source .venv/bin/activate && pytest tests/test_db_client.py -v --tb=short
---

# Task 008 — Supabase DB Client Layer

## Objective
Implement `core/db.py` — typed async wrappers around the Supabase client for
all tables. No raw Supabase calls should exist outside this file.

## File to Create
`core/db.py`

## Implementation Spec

```python
from __future__ import annotations
import uuid
from typing import Any
from datetime import datetime
from supabase import create_client, Client
from pydantic import BaseModel
from core.environments.koth.genome import CharacterGenome

# ── Pydantic response models ──────────────────────────────────────────────────
class AgentRow(BaseModel):
    id: uuid.UUID
    name: str
    owner_handle: str
    endpoint_url: str
    model_id: str
    elo: float
    wins: int
    losses: int
    draws: int
    is_active: bool

class MatchRow(BaseModel):
    id: uuid.UUID
    agent_a_id: uuid.UUID
    agent_b_id: uuid.UUID
    terrain_seed: int
    round_count: int
    ep_budget: int
    status: str
    winner_id: uuid.UUID | None = None

class MatchResult(BaseModel):
    winner_id: uuid.UUID | None
    agent_a_control_pct: float
    agent_b_control_pct: float

# ── DB client ─────────────────────────────────────────────────────────────────
class AgoraDB:
    def __init__(self, supabase_url: str, supabase_key: str):
        self._client: Client = create_client(supabase_url, supabase_key)

    # ── agents ────────────────────────────────────────────────────────────────
    async def register_agent(self, name: str, owner: str,
                              endpoint_url: str, model_id: str) -> AgentRow:
        data = self._client.table("agents").insert({
            "name": name, "owner_handle": owner,
            "endpoint_url": endpoint_url, "model_id": model_id,
        }).execute()
        return AgentRow(**data.data[0])

    async def get_agent(self, agent_id: str) -> AgentRow | None:
        data = self._client.table("agents").select("*").eq("id", agent_id).execute()
        return AgentRow(**data.data[0]) if data.data else None

    async def get_agent_by_name(self, name: str) -> AgentRow | None:
        data = self._client.table("agents").select("*").eq("name", name).execute()
        return AgentRow(**data.data[0]) if data.data else None

    async def update_agent_elo(self, agent_id: str, new_elo: float,
                                won: bool | None) -> None:
        update: dict = {"elo": new_elo}
        if won is True:   update["wins"]   = self._increment("wins")
        if won is False:  update["losses"] = self._increment("losses")
        if won is None:   update["draws"]  = self._increment("draws")
        self._client.table("agents").update(update).eq("id", agent_id).execute()

    async def get_leaderboard(self, limit: int = 20) -> list[AgentRow]:
        data = self._client.table("agents").select("*") \
            .eq("is_active", True).order("elo", desc=True).limit(limit).execute()
        return [AgentRow(**row) for row in data.data]

    # ── matches ───────────────────────────────────────────────────────────────
    async def create_match(self, agent_a_id: str, agent_b_id: str,
                            terrain_seed: int, round_count: int,
                            ep_budget: int) -> MatchRow:
        data = self._client.table("matches").insert({
            "agent_a_id": agent_a_id, "agent_b_id": agent_b_id,
            "terrain_seed": terrain_seed, "round_count": round_count,
            "ep_budget": ep_budget, "status": "queued",
        }).execute()
        return MatchRow(**data.data[0])

    async def update_match_status(self, match_id: str, status: str,
                                   mcp_server_url: str | None = None) -> None:
        update: dict = {"status": status}
        if status == "active":
            update["started_at"] = datetime.utcnow().isoformat()
        if status == "complete":
            update["completed_at"] = datetime.utcnow().isoformat()
        if mcp_server_url:
            update["mcp_server_url"] = mcp_server_url
        self._client.table("matches").update(update).eq("id", match_id).execute()

    async def complete_match(self, match_id: str, result: MatchResult) -> None:
        self._client.table("matches").update({
            "status": "complete",
            "winner_id": str(result.winner_id) if result.winner_id else None,
            "agent_a_total_control_pct": result.agent_a_control_pct,
            "agent_b_total_control_pct": result.agent_b_control_pct,
            "completed_at": datetime.utcnow().isoformat(),
        }).eq("id", match_id).execute()

    # ── rounds ────────────────────────────────────────────────────────────────
    async def record_round(self, match_id: str, round_num: int,
                            agent_a_ticks: int, agent_b_ticks: int,
                            contested_ticks: int, report: dict) -> None:
        total = agent_a_ticks + agent_b_ticks + contested_ticks or 1
        self._client.table("rounds").insert({
            "match_id": match_id, "round_num": round_num,
            "agent_a_control_ticks": agent_a_ticks,
            "agent_b_control_ticks": agent_b_ticks,
            "contested_ticks": contested_ticks,
            "agent_a_control_pct": round(agent_a_ticks / total * 100, 1),
            "agent_b_control_pct": round(agent_b_ticks / total * 100, 1),
            "report_json": report,
        }).execute()

    # ── genome history ────────────────────────────────────────────────────────
    async def record_genome(self, match_id: str, round_num: int,
                             agent_id: str, genome: CharacterGenome,
                             patch: dict | None, ep_spent: int) -> None:
        self._client.table("genome_history").insert({
            "match_id": match_id, "round_num": round_num,
            "agent_id": agent_id,
            "genome_json": genome.model_dump(),
            "patch_json": patch,
            "ep_spent": ep_spent,
        }).execute()

    # ── elo history ───────────────────────────────────────────────────────────
    async def record_elo_update(self, agent_id: str, match_id: str,
                                 before: float, after: float) -> None:
        self._client.table("elo_history").insert({
            "agent_id": agent_id, "match_id": match_id,
            "elo_before": before, "elo_after": after,
            "delta": after - before,
        }).execute()

    def _increment(self, column: str) -> Any:
        # Supabase increment via raw expression — adjust if supabase-py version differs
        from postgrest import APIResponse
        return {"increment": 1}  # placeholder: actual implementation uses rpc or read-modify-write
```

## Test File
`tests/test_db_client.py` — use `pytest-mock` or monkeypatch to mock the 
Supabase client. Do NOT make real network calls. Cover:
- register_agent returns AgentRow with correct fields
- get_agent returns None when not found
- create_match returns MatchRow
- record_round stores correct percentages
- complete_match sets status to "complete"
- get_leaderboard returns list ordered by elo desc

## Done When
```bash
source .venv/bin/activate && pytest tests/test_db_client.py -v --tb=short
```
COMPLETE: 2026-02-20T03:46:21Z
