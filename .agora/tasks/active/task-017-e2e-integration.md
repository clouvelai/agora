---
id: task-017
round: 7
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: task-014,task-015,task-016
verify: source .venv/bin/activate && pytest tests/test_e2e.py -v --tb=short -m e2e
---

# Task 017 — End-to-End Integration Test

## Objective
Write `tests/test_e2e.py` — an integration test that runs a full 2-round match
between two reference agents in-process, without Discord or Supabase.

## What a Passing E2E Test Proves
1. KothEnv can run through a full 2-round lifecycle
2. MCP server correctly mediates tool calls
3. Match orchestrator drives evolution windows and simulations
4. Genome changes committed in round 1 persist into round 2
5. is_terminal() returns a winner at end of match

## Test Implementation

```python
import pytest
import asyncio
from core.environments.koth.env import KothEnv
from core.environments.koth.genome import CharacterGenome
from core.orchestrator.elo import calculate_update

@pytest.mark.e2e
@pytest.mark.asyncio
async def test_full_2_round_match():
    """Full match lifecycle with mocked physics (no PyBullet required)."""
    from unittest.mock import patch, MagicMock
    from core.environments.koth.physics import SimulationResult, CharacterState

    # Mock physics to return deterministic result
    mock_result = SimulationResult(
        agent_a_control_ticks=2000,
        agent_b_control_ticks=1200,
        contested_ticks=400,
        total_ticks=3600,
        agent_a_states=[], agent_b_states=[],
        events=[],
    )

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        env = KothEnv(
            match_id="test-match-001",
            agent_a_id="agent-a",
            agent_b_id="agent-b",
            terrain_seed=42,
            round_count=2,
            ep_budget_per_round=50,
        )

        # Round 1 evolution: agent-a changes speed
        env.begin_evolution_window("agent-a")
        env.begin_evolution_window("agent-b")

        result_a = env.handle_tool_call("propose_genome_change",
            {"patch": {"locomotion": {"speed": 0.8}}}, "agent-a")
        assert result_a.content["valid"] is True
        assert result_a.content["ep_cost"] == 1

        env.handle_tool_call("commit_evolution", {}, "agent-a")
        env.handle_tool_call("commit_evolution", {}, "agent-b")

        env.end_evolution_window("agent-a")
        env.end_evolution_window("agent-b")

        # Simulate round 1
        sim_result = env.run_simulation()
        assert sim_result.agent_a_control_ticks == 2000

        # Verify genome change persisted
        genome_resp = env.handle_tool_call("get_character_genome", {}, "agent-a")
        assert genome_resp.content["locomotion"]["speed"] == 0.8

        # Verify round report available
        report_resp = env.handle_tool_call("get_round_report", {"round_id": 0}, "agent-a")
        assert "my_agent" in report_resp.content["hill_control"]

        # Round 2 evolution: agent-a unlocks shield_burst
        env.begin_evolution_window("agent-a")
        env.begin_evolution_window("agent-b")

        skill_result = env.handle_tool_call("propose_genome_change",
            {"patch": {"skills": ["shield_burst", "ground_anchor", "sprint"]}}, "agent-a")
        assert skill_result.content["valid"] is True

        env.handle_tool_call("commit_evolution", {}, "agent-a")
        env.handle_tool_call("commit_evolution", {}, "agent-b")

        env.end_evolution_window("agent-a")
        env.end_evolution_window("agent-b")

        sim_result_2 = env.run_simulation()

        # Match should be terminal
        is_done, winner = env.is_terminal()
        assert is_done is True
        assert winner == "agent-a"  # agent-a had 2000 ticks per round vs 1200

        # Elo calculation
        elo_update = calculate_update(1200.0, 1200.0, 1.0, 0, 0)
        assert elo_update.agent_a_after > 1200
        assert elo_update.agent_b_after < 1200
        assert abs(elo_update.agent_a_delta + elo_update.agent_b_delta) < 0.01

@pytest.mark.e2e
def test_negotiation_env_stub():
    """NegotiationEnv stub satisfies GameEnvironment protocol."""
    try:
        from core.environments.negotiation.env import NegotiationEnv
        from core.environments.base import GameEnvironment
        env = NegotiationEnv("match-001", "agent-a", "agent-b")
        assert isinstance(env, GameEnvironment)
    except ImportError:
        pytest.skip("NegotiationEnv not yet implemented")
```

Also create `core/environments/negotiation/__init__.py` and a stub
`core/environments/negotiation/env.py` that satisfies the Protocol with
minimal implementations (all methods return placeholder data).

## Done When
```bash
source .venv/bin/activate && pytest tests/test_e2e.py -v -m e2e --tb=short
# Both tests must pass (or negotiation test skips gracefully)
```
2026-02-20T04:24:00Z — moved to active
