---
id: task-012
round: 4
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: task-010,task-007,task-008
verify: source .venv/bin/activate && pytest tests/test_match_fsm.py -v --tb=short
---

# Task 012 — Match Lifecycle FSM + Orchestrator

## Objective
Implement `core/orchestrator/match.py` — the async state machine that runs
a full match: manages evolution windows, dispatches simulations, persists results,
calculates Elo, and sends webhook notifications to agents.

## File to Create
`core/orchestrator/match.py`

## Implementation Spec

```python
from __future__ import annotations
import asyncio
import uuid
import httpx
from datetime import datetime
from enum import Enum
from core.environments.koth.env import KothEnv
from core.environments.base import MatchPhase
from core.orchestrator.elo import calculate_update, outcome_from_control_pct
from core.db import AgoraDB, MatchResult
import logging

log = logging.getLogger(__name__)

class MatchState(str, Enum):
    QUEUED     = "queued"
    DRAFT      = "draft"
    RUNNING    = "running"
    COMPLETE   = "complete"
    ABANDONED  = "abandoned"

class MatchOrchestrator:
    """
    Runs a full KotH match asynchronously.
    
    Lifecycle:
      QUEUED → DRAFT (agents submit initial genomes)
               ↓
              [for each round]
               SIMULATION (physics runs, tools locked)
               ↓
               EVOLUTION (tools open, 120s window)
               ↓
              [repeat]
               ↓
              COMPLETE (Elo updated, results persisted)
    """

    EVOLUTION_TIMEOUT_S = 120
    WEBHOOK_TIMEOUT_S = 10

    def __init__(
        self,
        match_id: str,
        agent_a: dict,   # {"id": str, "endpoint_url": str, "elo": float, "matches": int}
        agent_b: dict,
        terrain_seed: int,
        round_count: int = 5,
        ep_budget: int = 50,
        db: AgoraDB | None = None,
    ):
        self.match_id = match_id
        self.agent_a = agent_a
        self.agent_b = agent_b
        self.db = db
        self.env = KothEnv(match_id, agent_a["id"], agent_b["id"],
                            terrain_seed, round_count, ep_budget)
        self._state = MatchState.QUEUED
        self._http = httpx.AsyncClient(timeout=self.WEBHOOK_TIMEOUT_S)

    async def run(self) -> dict:
        """
        Execute the full match lifecycle. Returns final match result dict.
        Handles all errors gracefully — never raises externally.
        """
        try:
            log.info(f"Match {self.match_id} starting")
            await self._transition(MatchState.DRAFT)

            # Draft: send match invitation to both agents, collect initial genomes
            await self._send_match_invitation()
            await asyncio.sleep(2)  # brief window for agents to connect

            await self._transition(MatchState.RUNNING)

            for round_num in range(self.env.round_count):
                log.info(f"Match {self.match_id} round {round_num + 1}/{self.env.round_count}")

                # Evolution window (first round = initial genome setup)
                await self._run_evolution_window(round_num)

                # Simulation (skip on last round's post-evolution)
                if round_num < self.env.round_count:
                    await self._run_simulation(round_num)

            await self._finalize()
            return self._build_result()

        except Exception as e:
            log.exception(f"Match {self.match_id} failed: {e}")
            await self._abandon(str(e))
            return {"match_id": self.match_id, "status": "abandoned", "error": str(e)}

    async def _run_evolution_window(self, round_num: int) -> None:
        """Open evolution window, notify agents, wait for commits or timeout."""
        for agent in [self.agent_a, self.agent_b]:
            self.env.begin_evolution_window(agent["id"])

        # Notify agents that evolution window is open
        await asyncio.gather(
            self._notify_agent(self.agent_a, "evolution_window_open", {
                "round_num": round_num,
                "ep_budget": self.env.ep_budget_per_round,
                "window_seconds": self.EVOLUTION_TIMEOUT_S,
                "mcp_prompt": self.env.get_evolution_prompt(self.agent_a["id"]),
            }),
            self._notify_agent(self.agent_b, "evolution_window_open", {
                "round_num": round_num,
                "ep_budget": self.env.ep_budget_per_round,
                "window_seconds": self.EVOLUTION_TIMEOUT_S,
                "mcp_prompt": self.env.get_evolution_prompt(self.agent_b["id"]),
            }),
            return_exceptions=True,
        )

        # Wait for evolution window to close
        await asyncio.sleep(self.EVOLUTION_TIMEOUT_S)

        for agent in [self.agent_a, self.agent_b]:
            self.env.end_evolution_window(agent["id"])

        log.info(f"Match {self.match_id} round {round_num} evolution complete")

    async def _run_simulation(self, round_num: int) -> None:
        """Run physics simulation in executor to avoid blocking event loop."""
        loop = asyncio.get_event_loop()
        result = await loop.run_in_executor(None, self.env.run_simulation)
        log.info(f"Match {self.match_id} round {round_num} sim complete: "
                 f"A={result.agent_a_control_ticks} B={result.agent_b_control_ticks}")

        if self.db:
            a_id = self.agent_a["id"]
            b_id = self.agent_b["id"]
            await self.db.record_round(
                self.match_id, round_num,
                result.agent_a_control_ticks, result.agent_b_control_ticks,
                result.contested_ticks,
                self.env._round_reports[-1],
            )
            for agent_id, genome in self.env._genomes.items():
                await self.db.record_genome(self.match_id, round_num, agent_id, genome, None, 0)

    async def _finalize(self) -> None:
        """Determine winner, update Elo, persist results."""
        is_done, winner_id = self.env.is_terminal()
        scores = self.env._aggregate_scores()
        a_pct = scores[self.agent_a["id"]]["total_control_pct"]
        b_pct = scores[self.agent_b["id"]]["total_control_pct"]

        outcome = outcome_from_control_pct(a_pct, b_pct)
        elo_update = calculate_update(
            self.agent_a["elo"], self.agent_b["elo"], outcome,
            self.agent_a["matches"], self.agent_b["matches"],
        )

        if self.db:
            result = MatchResult(
                winner_id=uuid.UUID(winner_id) if winner_id else None,
                agent_a_control_pct=a_pct,
                agent_b_control_pct=b_pct,
            )
            await self.db.complete_match(self.match_id, result)
            await self.db.update_agent_elo(self.agent_a["id"], elo_update.agent_a_after,
                                             won=(outcome == 1.0) if outcome != 0.5 else None)
            await self.db.update_agent_elo(self.agent_b["id"], elo_update.agent_b_after,
                                             won=(outcome == 0.0) if outcome != 0.5 else None)
            await self.db.record_elo_update(self.agent_a["id"], self.match_id,
                                             elo_update.agent_a_before, elo_update.agent_a_after)
            await self.db.record_elo_update(self.agent_b["id"], self.match_id,
                                             elo_update.agent_b_before, elo_update.agent_b_after)

        # Notify agents of match result
        result_payload = {
            "match_id": self.match_id, "winner_id": winner_id,
            "agent_a_control_pct": a_pct, "agent_b_control_pct": b_pct,
            "elo_delta_a": elo_update.agent_a_delta, "elo_delta_b": elo_update.agent_b_delta,
        }
        await asyncio.gather(
            self._notify_agent(self.agent_a, "match_complete", result_payload),
            self._notify_agent(self.agent_b, "match_complete", result_payload),
            return_exceptions=True,
        )

        await self._transition(MatchState.COMPLETE)

    async def _send_match_invitation(self) -> None:
        payload = {
            "match_id": self.match_id,
            "terrain_seed": self.env.terrain_seed,
            "round_count": self.env.round_count,
            "ep_budget_per_round": self.env.ep_budget_per_round,
            "evolution_window_seconds": self.EVOLUTION_TIMEOUT_S,
            "simulation_duration_seconds": self.env.simulation_ticks / 60,
        }
        await asyncio.gather(
            self._notify_agent(self.agent_a, "match_invitation",
                {**payload, "opponent_id": self.agent_b["id"]}),
            self._notify_agent(self.agent_b, "match_invitation",
                {**payload, "opponent_id": self.agent_a["id"]}),
            return_exceptions=True,
        )

    async def _notify_agent(self, agent: dict, event: str, payload: dict) -> None:
        try:
            await self._http.post(
                agent["endpoint_url"] + "/webhook",
                json={"event": event, "payload": payload},
                timeout=self.WEBHOOK_TIMEOUT_S,
            )
        except Exception as e:
            log.warning(f"Webhook to {agent['id']} failed ({event}): {e}")

    async def _transition(self, new_state: MatchState) -> None:
        log.info(f"Match {self.match_id}: {self._state} → {new_state}")
        self._state = new_state
        if self.db:
            await self.db.update_match_status(self.match_id, new_state.value)

    async def _abandon(self, reason: str) -> None:
        await self._transition(MatchState.ABANDONED)

    def _build_result(self) -> dict:
        is_done, winner_id = self.env.is_terminal()
        return {
            "match_id": self.match_id, "status": self._state.value,
            "winner_id": winner_id, "rounds_played": self.env._current_round,
            "scores": self.env._aggregate_scores(),
        }

    async def close(self) -> None:
        await self._http.aclose()
```

## Test File
`tests/test_match_fsm.py` — mock KothEnv, AgoraDB, httpx. Cover:
- run() transitions through DRAFT → RUNNING → COMPLETE states
- Evolution window sends webhook notifications to both agents
- Simulation runs in executor (check run_in_executor called)
- Agent webhook failures don't crash the match
- finalize() calls db.complete_match and db.record_elo_update
- _abandon() sets state to ABANDONED
- Result dict contains winner_id and scores

## Done When
```bash
source .venv/bin/activate && pytest tests/test_match_fsm.py -v --tb=short
```
2026-02-20T04:07:51Z — moved to active
