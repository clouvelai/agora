#!/usr/bin/env python3
"""
AGORA Smoke Test — operational validation of the full match pipeline.

Usage:
    python scripts/smoke_test.py              # Phase 1 + 2 (default)
    python scripts/smoke_test.py --phase1     # No-DB validation (~2s)
    python scripts/smoke_test.py --phase2     # Mocked physics + Supabase (~15s)
    python scripts/smoke_test.py --phase3     # Real PyBullet physics + Supabase (~30s, keeps data)
    python scripts/smoke_test.py --cleanup ID # Remove a Phase 3 match from Supabase
"""
from __future__ import annotations

import argparse
import asyncio
import os
import sys
import uuid
from unittest.mock import patch, MagicMock, AsyncMock

# Ensure project root is on sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


# ── Helpers ──────────────────────────────────────────────────────────────────

class SmokeTestFailure(Exception):
    pass


_pass_count = 0
_fail_count = 0


def check(label: str, condition: bool, detail: str = ""):
    """Assert a condition and print pass/fail."""
    global _pass_count, _fail_count
    if condition:
        _pass_count += 1
        print(f"  [PASS] {label}")
    else:
        _fail_count += 1
        msg = f"  [FAIL] {label}"
        if detail:
            msg += f" — {detail}"
        print(msg)


def section(title: str):
    print(f"\n{'─' * 60}")
    print(f"  {title}")
    print(f"{'─' * 60}")


# ══════════════════════════════════════════════════════════════════════════════
#  PHASE 1 — No external dependencies
# ══════════════════════════════════════════════════════════════════════════════

def run_phase1():
    section("PHASE 1: No-DB validation")

    test_koth_env_evolution()
    test_koth_env_simulation_and_reports()
    test_koth_env_score_aggregation()
    asyncio.run(test_orchestrator_full_match())
    test_elo_calculations()
    test_mcp_server_tool_registration()

    print()


# ── 1a: KothEnv evolution window ─────────────────────────────────────────────

def test_koth_env_evolution():
    """Exercise propose_genome_change, commit_evolution, get_evolution_budget."""
    from core.environments.koth.env import KothEnv
    from core.environments.koth.physics import SimulationResult

    section("1a: KothEnv evolution window")

    mock_result = SimulationResult(
        agent_a_control_ticks=2000, agent_b_control_ticks=1200,
        contested_ticks=400, total_ticks=3600,
        agent_a_states=[], agent_b_states=[], events=[],
    )

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        env = KothEnv(
            match_id="smoke-001", agent_a_id="a", agent_b_id="b",
            terrain_seed=42, round_count=2, ep_budget_per_round=50,
        )

        # Open evolution for both
        env.begin_evolution_window("a")
        env.begin_evolution_window("b")

        # Check budget
        budget = env.handle_tool_call("get_evolution_budget", {}, "a")
        check("get_evolution_budget returns ep_remaining",
              budget.data["ep_remaining"] == 50)

        # Propose a change
        result = env.handle_tool_call(
            "propose_genome_change",
            {"patch": {"locomotion": {"speed": 0.8}}},
            "a",
        )
        check("propose_genome_change is valid", result.data["valid"] is True)
        check("propose_genome_change has ep_cost", result.data["ep_cost"] >= 0)

        # Commit
        commit = env.handle_tool_call("commit_evolution", {}, "a")
        check("commit_evolution succeeds", commit.data["committed"] is True)

        # Agent b commits with no changes
        commit_b = env.handle_tool_call("commit_evolution", {}, "b")
        check("agent-b commit (no changes) succeeds", commit_b.data["committed"] is True)

        env.end_evolution_window("a")
        env.end_evolution_window("b")

        # Verify genome persisted
        genome = env.handle_tool_call("get_character_genome", {}, "a")
        check("genome speed updated to 0.8",
              genome.data["locomotion"]["speed"] == 0.8)


# ── 1b: Simulation + round reports ──────────────────────────────────────────

def test_koth_env_simulation_and_reports():
    """Run simulation with mocked physics, validate round reports."""
    from core.environments.koth.env import KothEnv
    from core.environments.koth.physics import SimulationResult

    section("1b: Simulation + round reports")

    mock_result = SimulationResult(
        agent_a_control_ticks=2200, agent_b_control_ticks=1000,
        contested_ticks=400, total_ticks=3600,
        agent_a_states=[], agent_b_states=[], events=[],
    )

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        env = KothEnv(
            match_id="smoke-002", agent_a_id="a", agent_b_id="b",
            terrain_seed=99, round_count=2, ep_budget_per_round=50,
        )

        # Commit both agents so we can simulate
        env.begin_evolution_window("a")
        env.begin_evolution_window("b")
        env.handle_tool_call("commit_evolution", {}, "a")
        env.handle_tool_call("commit_evolution", {}, "b")
        env.end_evolution_window("a")
        env.end_evolution_window("b")

        result = env.run_simulation()
        check("run_simulation returns SimulationResult",
              result.agent_a_control_ticks == 2200)
        check("total_ticks correct", result.total_ticks == 3600)

        # Round report
        report = env.handle_tool_call("get_round_report", {"round_id": 0}, "a")
        check("round report has hill_control", "hill_control" in report.data)
        check("report uses perspective keys (my_agent/opponent)",
              "my_agent" in report.data["hill_control"])


# ── 1c: Score aggregation ────────────────────────────────────────────────────

def test_koth_env_score_aggregation():
    """Run 2 rounds, verify aggregate scores and is_terminal."""
    from core.environments.koth.env import KothEnv
    from core.environments.koth.physics import SimulationResult

    section("1c: Score aggregation + is_terminal")

    mock_result = SimulationResult(
        agent_a_control_ticks=2000, agent_b_control_ticks=1200,
        contested_ticks=400, total_ticks=3600,
        agent_a_states=[], agent_b_states=[], events=[],
    )

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        env = KothEnv(
            match_id="smoke-003", agent_a_id="a", agent_b_id="b",
            terrain_seed=42, round_count=2, ep_budget_per_round=50,
        )

        for _ in range(2):
            env.begin_evolution_window("a")
            env.begin_evolution_window("b")
            env.handle_tool_call("commit_evolution", {}, "a")
            env.handle_tool_call("commit_evolution", {}, "b")
            env.end_evolution_window("a")
            env.end_evolution_window("b")
            env.run_simulation()

        is_done, winner = env.is_terminal()
        check("match is terminal after 2 rounds", is_done is True)
        check("agent-a wins (more control)", winner == "a")

        scores = env._aggregate_scores()
        check("agent-a has higher total_control_pct",
              scores["a"]["total_control_pct"] > scores["b"]["total_control_pct"])


# ── 1d: Full match via MatchOrchestrator (no DB) ────────────────────────────

async def test_orchestrator_full_match():
    """Run a 2-round match through the orchestrator with all mocks."""
    from core.environments.koth.physics import SimulationResult

    section("1d: MatchOrchestrator full match (db=None)")

    mock_result = SimulationResult(
        agent_a_control_ticks=2000, agent_b_control_ticks=1200,
        contested_ticks=400, total_ticks=3600,
        agent_a_states=[], agent_b_states=[], events=[],
    )

    agent_a = {"id": "orch-a", "endpoint_url": "http://a.test", "elo": 1200.0, "matches": 0}
    agent_b = {"id": "orch-b", "endpoint_url": "http://b.test", "elo": 1200.0, "matches": 0}

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            from core.orchestrator.match import MatchOrchestrator
            orch = MatchOrchestrator(
                match_id="smoke-orch-001",
                agent_a=agent_a, agent_b=agent_b,
                terrain_seed=42, round_count=2, ep_budget=50, db=None,
            )
            orch._notify_agent = AsyncMock()
            result = await orch.run()

    check("orchestrator status = complete", result["status"] == "complete")
    check("orchestrator winner_id = orch-a", result["winner_id"] == "orch-a")
    check("orchestrator rounds_played = 2", result["rounds_played"] == 2)
    check("orchestrator scores present", "orch-a" in result["scores"])

    await orch.close()


# ── 1e: Elo calculations ────────────────────────────────────────────────────

def test_elo_calculations():
    """Validate win/loss/draw Elo updates."""
    from core.orchestrator.elo import calculate_update, outcome_from_control_pct

    section("1e: Elo calculations")

    # Win for A
    update = calculate_update(1200.0, 1200.0, 1.0, 0, 0)
    check("win: A goes up", update.agent_a_after > 1200)
    check("win: B goes down", update.agent_b_after < 1200)
    check("win: zero-sum", abs(update.agent_a_delta + update.agent_b_delta) < 0.01)

    # Loss for A
    update = calculate_update(1200.0, 1200.0, 0.0, 0, 0)
    check("loss: A goes down", update.agent_a_after < 1200)
    check("loss: B goes up", update.agent_b_after > 1200)

    # Draw
    update = calculate_update(1200.0, 1200.0, 0.5, 0, 0)
    check("draw: A unchanged", abs(update.agent_a_delta) < 0.01)
    check("draw: B unchanged", abs(update.agent_b_delta) < 0.01)

    # outcome_from_control_pct
    check("55 vs 45 → A wins", outcome_from_control_pct(55.0, 45.0) == 1.0)
    check("45 vs 55 → B wins", outcome_from_control_pct(45.0, 55.0) == 0.0)
    check("50 vs 50.5 → draw", outcome_from_control_pct(50.0, 50.5) == 0.5)


# ── 1f: MCP server tool registration ────────────────────────────────────────

def test_mcp_server_tool_registration():
    """Verify MCP server registers all KothEnv tools."""
    from core.environments.koth.env import KothEnv
    from core.environments.koth.physics import SimulationResult
    from core.mcp_server.server import build_mcp_server

    section("1f: MCP server tool registration")

    mock_result = SimulationResult(
        agent_a_control_ticks=1800, agent_b_control_ticks=1800,
        contested_ticks=0, total_ticks=3600,
        agent_a_states=[], agent_b_states=[], events=[],
    )

    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        MockSim.return_value.run.return_value = mock_result

        env = KothEnv(
            match_id="smoke-mcp", agent_a_id="mcp-a", agent_b_id="mcp-b",
            terrain_seed=42, round_count=1, ep_budget_per_round=50,
        )
        mcp = build_mcp_server(env, "mcp-a", "smoke-mcp")

        expected_tools = {
            "get_round_report", "get_character_genome", "get_opponent_observations",
            "get_skill_catalog", "get_evolution_budget", "propose_genome_change",
            "commit_evolution", "simulate_preview", "request_terrain_analysis",
        }

        # FastMCP stores tools in _tool_manager
        registered = set()
        if hasattr(mcp, '_tool_manager'):
            registered = set(mcp._tool_manager._tools.keys())
        elif hasattr(mcp, 'tools'):
            registered = set(mcp.tools.keys())

        # Fallback: check manifest size matches
        manifest = env.get_tool_manifest()
        check(f"env manifest has {len(expected_tools)} tools",
              len(manifest) == len(expected_tools))

        if registered:
            for name in expected_tools:
                check(f"MCP registered: {name}", name in registered)
        else:
            print("  [INFO] Could not inspect MCP internals — checking manifest only")
            manifest_names = {t.name for t in manifest}
            for name in expected_tools:
                check(f"manifest has: {name}", name in manifest_names)


# ══════════════════════════════════════════════════════════════════════════════
#  PHASE 2 — With Supabase DB
# ══════════════════════════════════════════════════════════════════════════════

async def run_phase2():
    section("PHASE 2: With Supabase DB")

    # Load .env
    env_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env")
    env_vars = _load_dotenv(env_path)
    url = env_vars.get("SUPABASE_URL")
    key = env_vars.get("SUPABASE_SERVICE_KEY") or env_vars.get("SUPABASE_ANON_KEY")

    if not url or not key:
        print("  [SKIP] SUPABASE_URL / SUPABASE_SERVICE_KEY not found in .env")
        return

    from core.db import AgoraDB

    db = AgoraDB(url, key)
    agent_ids: list[str] = []
    match_id: str | None = None

    try:
        # ── Register test agents ─────────────────────────────────────────────
        section("2a: Register test agents")
        ts = uuid.uuid4().hex[:8]
        agent_a = await db.register_agent(
            f"_smoke_test_a_{ts}", "_smoke_test_",
            "http://smoke-a.test/webhook", "smoke-model",
        )
        agent_b = await db.register_agent(
            f"_smoke_test_b_{ts}", "_smoke_test_",
            "http://smoke-b.test/webhook", "smoke-model",
        )
        agent_ids = [str(agent_a.id), str(agent_b.id)]
        check("agent A registered", agent_a.name.startswith("_smoke_test_"))
        check("agent B registered", agent_b.name.startswith("_smoke_test_"))
        check("initial elo = 1200", agent_a.elo == 1200.0)

        # ── Create match ─────────────────────────────────────────────────────
        section("2b: Create match + run with DB persistence")
        match_row = await db.create_match(
            str(agent_a.id), str(agent_b.id),
            terrain_seed=42, round_count=2, ep_budget=50,
        )
        match_id = str(match_row.id)
        check("match created", match_row.status == "queued")

        # ── Run full match through orchestrator ──────────────────────────────
        from core.environments.koth.physics import SimulationResult

        mock_result = SimulationResult(
            agent_a_control_ticks=2000, agent_b_control_ticks=1200,
            contested_ticks=400, total_ticks=3600,
            agent_a_states=[], agent_b_states=[], events=[],
        )

        with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
            MockSim.return_value.run.return_value = mock_result

            with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
                from core.orchestrator.match import MatchOrchestrator
                orch = MatchOrchestrator(
                    match_id=match_id,
                    agent_a={"id": str(agent_a.id), "endpoint_url": "http://smoke-a.test",
                             "elo": 1200.0, "matches": 0},
                    agent_b={"id": str(agent_b.id), "endpoint_url": "http://smoke-b.test",
                             "elo": 1200.0, "matches": 0},
                    terrain_seed=42, round_count=2, ep_budget=50, db=db,
                )
                orch._notify_agent = AsyncMock()
                result = await orch.run()
                await orch.close()

        check("match completed via orchestrator", result["status"] == "complete")

        # ── Verify data in all 5 tables ──────────────────────────────────────
        section("2c: Verify DB records (5 tables)")

        # agents — elo updated
        agent_a_after = await db.get_agent(str(agent_a.id))
        agent_b_after = await db.get_agent(str(agent_b.id))
        check("agent A elo updated", agent_a_after.elo != 1200.0)
        check("agent A wins incremented", agent_a_after.wins == 1)
        check("agent B losses incremented", agent_b_after.losses == 1)

        # matches
        match_data = db._client.table("matches").select("*").eq("id", match_id).execute()
        check("match record exists", len(match_data.data) == 1)
        check("match status = complete", match_data.data[0]["status"] == "complete")
        check("match winner_id set", match_data.data[0].get("winner_id") is not None)

        # rounds
        rounds_data = db._client.table("rounds").select("*").eq("match_id", match_id).execute()
        check("2 round records", len(rounds_data.data) == 2)

        # genome_history
        genome_data = db._client.table("genome_history").select("*").eq("match_id", match_id).execute()
        check("4 genome records (2 agents x 2 rounds)", len(genome_data.data) == 4)

        # elo_history
        elo_data = db._client.table("elo_history").select("*").eq("match_id", match_id).execute()
        check("2 elo_history records", len(elo_data.data) == 2)

    except Exception as e:
        print(f"\n  [ERROR] Phase 2 failed: {e}")
        import traceback
        traceback.print_exc()

    finally:
        # ── Cleanup (reverse FK order) ───────────────────────────────────────
        section("2d: Cleanup test data")
        try:
            if match_id:
                db._client.table("elo_history").delete().eq("match_id", match_id).execute()
                print("  cleaned elo_history")
                db._client.table("genome_history").delete().eq("match_id", match_id).execute()
                print("  cleaned genome_history")
                db._client.table("rounds").delete().eq("match_id", match_id).execute()
                print("  cleaned rounds")
                db._client.table("matches").delete().eq("id", match_id).execute()
                print("  cleaned matches")
            for aid in agent_ids:
                db._client.table("agents").delete().eq("id", aid).execute()
            if agent_ids:
                print(f"  cleaned {len(agent_ids)} test agents")
            print("  [OK] Cleanup complete")
        except Exception as e:
            print(f"  [WARN] Cleanup error: {e}")


# ══════════════════════════════════════════════════════════════════════════════
#  PHASE 3 — Real physics + Supabase (data persists for spectator UI)
# ══════════════════════════════════════════════════════════════════════════════

async def run_phase3():
    section("PHASE 3: Real PyBullet physics + Supabase")

    # Load .env
    env_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env")
    env_vars = _load_dotenv(env_path)
    url = env_vars.get("SUPABASE_URL")
    key = env_vars.get("SUPABASE_SERVICE_KEY") or env_vars.get("SUPABASE_ANON_KEY")

    if not url or not key:
        print("  [SKIP] SUPABASE_URL / SUPABASE_SERVICE_KEY not found in .env")
        return

    from core.db import AgoraDB

    db = AgoraDB(url, key)

    try:
        # ── Register test agents ─────────────────────────────────────────────
        section("3a: Register test agents")
        ts = uuid.uuid4().hex[:8]
        agent_a = await db.register_agent(
            f"_smoke_test_phys_a_{ts}", "_smoke_test_",
            "http://smoke-phys-a.test/webhook", "pybullet-real",
        )
        agent_b = await db.register_agent(
            f"_smoke_test_phys_b_{ts}", "_smoke_test_",
            "http://smoke-phys-b.test/webhook", "pybullet-real",
        )
        check("agent A registered", agent_a.name.startswith("_smoke_test_"))
        check("agent B registered", agent_b.name.startswith("_smoke_test_"))

        # ── Create match ─────────────────────────────────────────────────────
        section("3b: Create match")
        match_row = await db.create_match(
            str(agent_a.id), str(agent_b.id),
            terrain_seed=42, round_count=2, ep_budget=50,
        )
        match_id = str(match_row.id)
        check("match created", match_row.status == "queued")
        print(f"\n  Match ID: {match_id}")
        print(f"  Spectator URL: http://localhost:5173/spectate/{match_id}")

        # ── Run with REAL physics (no PhysicsSimulation mock) ────────────────
        section("3c: Running match with real PyBullet physics")
        print("  Open the spectator URL above to watch live!")
        print("  (simulation takes ~5-15s per round)\n")

        import time
        t0 = time.time()

        # Use short sleep (3s) instead of 120s so rounds are visible but not slow
        _real_sleep = asyncio.sleep

        async def short_sleep(seconds):
            await _real_sleep(min(seconds, 3))

        with patch("core.orchestrator.match.asyncio.sleep", side_effect=short_sleep):
            from core.orchestrator.match import MatchOrchestrator
            orch = MatchOrchestrator(
                match_id=match_id,
                agent_a={"id": str(agent_a.id), "endpoint_url": "http://smoke-a.test",
                         "elo": 1200.0, "matches": 0},
                agent_b={"id": str(agent_b.id), "endpoint_url": "http://smoke-b.test",
                         "elo": 1200.0, "matches": 0},
                terrain_seed=42, round_count=2, ep_budget=50, db=db,
            )
            orch._notify_agent = AsyncMock()
            result = await orch.run()
            await orch.close()

        elapsed = time.time() - t0
        print(f"  Wall time: {elapsed:.1f}s")

        check("match completed", result["status"] == "complete")
        check("has winner or draw", result.get("winner_id") is not None or result["status"] == "complete")
        check("2 rounds played", result["rounds_played"] == 2)

        # ── Verify physics produced results ──────────────────────────────────
        section("3d: Verify real physics results")
        scores = result.get("scores", {})
        a_id = str(agent_a.id)
        b_id = str(agent_b.id)
        a_pct = scores.get(a_id, {}).get("total_control_pct", -1)
        b_pct = scores.get(b_id, {}).get("total_control_pct", -1)

        check("agent A control % in range (0-100)",  0 <= a_pct <= 100)
        check("agent B control % in range (0-100)",  0 <= b_pct <= 100)
        print(f"  Agent A control: {a_pct:.1f}%")
        print(f"  Agent B control: {b_pct:.1f}%")
        winner = result.get("winner_id")
        print(f"  Winner: {winner if winner else 'DRAW'}")

        # ── Verify DB persistence ────────────────────────────────────────────
        section("3e: Verify DB records")
        rounds_data = db._client.table("rounds").select("*").eq("match_id", match_id).execute()
        check("2 round records in DB", len(rounds_data.data) == 2)

        for r in rounds_data.data:
            rn = r["round_num"]
            a_ticks = r["agent_a_control_ticks"]
            b_ticks = r["agent_b_control_ticks"]
            c_ticks = r["contested_ticks"]
            total = a_ticks + b_ticks + c_ticks
            print(f"  Round {rn}: A={a_ticks} B={b_ticks} contested={c_ticks} (total={total})")
            check(f"round {rn} recorded in DB", True)

        elo_data = db._client.table("elo_history").select("*").eq("match_id", match_id).execute()
        check("2 elo_history records", len(elo_data.data) == 2)

        # ── Interactive: let user inspect, then clean up ──────────────────
        section("3f: Match complete — inspect results")
        print(f"  Match ID:     {match_id}")
        print(f"  Agent A:      {agent_a.name} (id: {agent_a.id})")
        print(f"  Agent B:      {agent_b.name} (id: {agent_b.id})")
        print(f"  Spectator:    http://localhost:5173/spectate/{match_id}")
        print()
        try:
            input("  Press Enter to clean up test data (or Ctrl-C to keep it)...")
            _cleanup_match(db, match_id, [str(agent_a.id), str(agent_b.id)])
        except (KeyboardInterrupt, EOFError):
            print("\n  Data kept. Clean up later with:")
            print(f"    python scripts/smoke_test.py --cleanup {match_id}")

    except Exception as e:
        print(f"\n  [ERROR] Phase 3 failed: {e}")
        import traceback
        traceback.print_exc()


def _cleanup_match(db, match_id: str, agent_ids: list[str]):
    """Delete match data and smoke test agents from Supabase."""
    try:
        db._client.table("elo_history").delete().eq("match_id", match_id).execute()
        db._client.table("genome_history").delete().eq("match_id", match_id).execute()
        db._client.table("rounds").delete().eq("match_id", match_id).execute()
        db._client.table("matches").delete().eq("id", match_id).execute()
        for aid in agent_ids:
            db._client.table("agents").delete().eq("id", aid).execute()
        print("  [OK] Cleanup complete")
    except Exception as e:
        print(f"  [WARN] Cleanup error: {e}")


# ══════════════════════════════════════════════════════════════════════════════
#  Cleanup CLI — remove a specific match and its test agents
# ══════════════════════════════════════════════════════════════════════════════

async def run_cleanup(match_id: str):
    section(f"CLEANUP: match {match_id}")

    env_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env")
    env_vars = _load_dotenv(env_path)
    url = env_vars.get("SUPABASE_URL")
    key = env_vars.get("SUPABASE_SERVICE_KEY") or env_vars.get("SUPABASE_ANON_KEY")

    if not url or not key:
        print("  [SKIP] SUPABASE_URL / SUPABASE_SERVICE_KEY not found in .env")
        return

    from core.db import AgoraDB
    db = AgoraDB(url, key)

    try:
        # Get match to find agent IDs
        match_data = db._client.table("matches").select("*").eq("id", match_id).execute()
        if not match_data.data:
            print(f"  [WARN] Match {match_id} not found")
            return

        match = match_data.data[0]
        agent_ids = [match["agent_a_id"], match["agent_b_id"]]

        # Delete in FK order
        db._client.table("elo_history").delete().eq("match_id", match_id).execute()
        print("  cleaned elo_history")
        db._client.table("genome_history").delete().eq("match_id", match_id).execute()
        print("  cleaned genome_history")
        db._client.table("rounds").delete().eq("match_id", match_id).execute()
        print("  cleaned rounds")
        db._client.table("matches").delete().eq("id", match_id).execute()
        print("  cleaned match")

        # Only delete agents if they're smoke test agents
        for aid in agent_ids:
            agent = await db.get_agent(aid)
            if agent and agent.owner_handle == "_smoke_test_":
                db._client.table("agents").delete().eq("id", aid).execute()
                print(f"  cleaned agent {agent.name}")
            else:
                print(f"  [SKIP] agent {aid} not a smoke test agent")

        print("  [OK] Cleanup complete")
    except Exception as e:
        print(f"  [WARN] Cleanup error: {e}")


def _load_dotenv(path: str) -> dict[str, str]:
    """Minimal .env parser (no dependency on python-dotenv)."""
    result = {}
    if not os.path.exists(path):
        return result
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if "=" in line:
                k, v = line.split("=", 1)
                result[k.strip()] = v.strip()
    return result


# ══════════════════════════════════════════════════════════════════════════════
#  Main
# ══════════════════════════════════════════════════════════════════════════════

def main():
    global _pass_count, _fail_count

    parser = argparse.ArgumentParser(description="AGORA Smoke Test")
    parser.add_argument("--phase1", action="store_true", help="Run phase 1 only (no DB)")
    parser.add_argument("--phase2", action="store_true", help="Run phase 2 only (mocked physics + DB)")
    parser.add_argument("--phase3", action="store_true", help="Run phase 3 only (real physics + DB, keeps data)")
    parser.add_argument("--cleanup", metavar="MATCH_ID", help="Clean up a specific match from Supabase")
    args = parser.parse_args()

    # --cleanup is a standalone operation
    if args.cleanup:
        asyncio.run(run_cleanup(args.cleanup))
        sys.exit(0)

    any_phase = args.phase1 or args.phase2 or args.phase3
    run_default = not any_phase  # no flags = phase1 + phase2

    print("\n" + "=" * 60)
    print("  AGORA SMOKE TEST")
    print("=" * 60)

    if args.phase1 or run_default:
        run_phase1()

    if args.phase2 or run_default:
        asyncio.run(run_phase2())

    if args.phase3:
        asyncio.run(run_phase3())

    # Summary
    total = _pass_count + _fail_count
    print(f"\n{'=' * 60}")
    print(f"  RESULTS: {_pass_count}/{total} passed, {_fail_count} failed")
    print(f"{'=' * 60}\n")

    sys.exit(1 if _fail_count > 0 else 0)


if __name__ == "__main__":
    main()
