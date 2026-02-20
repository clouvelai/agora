"""Tests for the Match Lifecycle FSM + Orchestrator."""
from __future__ import annotations
import asyncio
import sys
import uuid
from dataclasses import dataclass
from unittest.mock import AsyncMock, MagicMock, patch
import pytest

# Mock supabase before importing match module (avoids needing supabase installed)
if "supabase" not in sys.modules:
    _mock_supabase = MagicMock()
    sys.modules["supabase"] = _mock_supabase
    sys.modules["postgrest"] = MagicMock()

from core.orchestrator.match import MatchOrchestrator, MatchState


# ── Test fixtures ────────────────────────────────────────────────────────────

AGENT_A_ID = str(uuid.uuid4())
AGENT_B_ID = str(uuid.uuid4())

AGENT_A = {
    "id": AGENT_A_ID,
    "endpoint_url": "http://agent-a.test",
    "elo": 1200.0,
    "matches": 5,
}
AGENT_B = {
    "id": AGENT_B_ID,
    "endpoint_url": "http://agent-b.test",
    "elo": 1200.0,
    "matches": 5,
}

MATCH_ID = "test-match-001"
TERRAIN_SEED = 42
ROUND_COUNT = 3
EP_BUDGET = 50


@dataclass
class FakeSimResult:
    agent_a_control_ticks: int = 2000
    agent_b_control_ticks: int = 1000
    contested_ticks: int = 600
    total_ticks: int = 3600
    agent_a_states: list = None
    agent_b_states: list = None
    events: list = None

    def __post_init__(self):
        if self.agent_a_states is None:
            self.agent_a_states = []
        if self.agent_b_states is None:
            self.agent_b_states = []
        if self.events is None:
            self.events = []


def make_mock_env(round_count=ROUND_COUNT):
    """Create a mock KothEnv with all required attributes and methods."""
    env = MagicMock()
    env.round_count = round_count
    env.terrain_seed = TERRAIN_SEED
    env.ep_budget_per_round = EP_BUDGET
    env.simulation_ticks = 3600
    env._current_round = round_count  # After all rounds complete
    env._round_reports = [{"round_id": i} for i in range(round_count)]
    env._genomes = {AGENT_A_ID: MagicMock(), AGENT_B_ID: MagicMock()}

    env.begin_evolution_window = MagicMock()
    env.end_evolution_window = MagicMock()
    env.get_evolution_prompt = MagicMock(return_value="Evolve your genome.")

    sim_result = FakeSimResult()
    env.run_simulation = MagicMock(return_value=sim_result)

    total = sim_result.total_ticks
    a_pct = round(sim_result.agent_a_control_ticks / total * 100, 1)
    b_pct = round(sim_result.agent_b_control_ticks / total * 100, 1)
    env._aggregate_scores = MagicMock(return_value={
        AGENT_A_ID: {"total_control_pct": a_pct, "rounds_won": 2},
        AGENT_B_ID: {"total_control_pct": b_pct, "rounds_won": 1},
    })
    env.is_terminal = MagicMock(return_value=(True, AGENT_A_ID))

    return env


def make_mock_db():
    """Create a mock AgoraDB with all required async methods."""
    db = MagicMock()
    db.update_match_status = AsyncMock()
    db.complete_match = AsyncMock()
    db.update_agent_elo = AsyncMock()
    db.record_elo_update = AsyncMock()
    db.record_round = AsyncMock()
    db.record_genome = AsyncMock()
    return db


@pytest.fixture
def mock_env():
    return make_mock_env()


@pytest.fixture
def mock_db():
    return make_mock_db()


def make_orchestrator(env=None, db=None):
    """Create a MatchOrchestrator with a mocked KothEnv."""
    with patch("core.orchestrator.match.KothEnv") as MockKothEnv:
        mock_env_instance = env or make_mock_env()
        MockKothEnv.return_value = mock_env_instance
        orch = MatchOrchestrator(
            match_id=MATCH_ID,
            agent_a=AGENT_A,
            agent_b=AGENT_B,
            terrain_seed=TERRAIN_SEED,
            round_count=ROUND_COUNT,
            ep_budget=EP_BUDGET,
            db=db,
        )
    return orch


# ── State transition tests ───────────────────────────────────────────────────

class TestStateTransitions:
    async def test_run_transitions_through_states(self):
        """run() transitions through DRAFT → RUNNING → COMPLETE states."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            orch._notify_agent = AsyncMock()
            result = await orch.run()

        assert result["status"] == "complete"
        assert result["match_id"] == MATCH_ID

        # Verify state transition calls to db
        status_calls = [call.args[1] for call in db.update_match_status.call_args_list]
        assert "draft" in status_calls
        assert "running" in status_calls
        assert "complete" in status_calls

        # Verify order: draft comes before running, running before complete
        draft_idx = status_calls.index("draft")
        running_idx = status_calls.index("running")
        complete_idx = status_calls.index("complete")
        assert draft_idx < running_idx < complete_idx

    async def test_initial_state_is_queued(self):
        """Orchestrator starts in QUEUED state."""
        orch = make_orchestrator()
        assert orch._state == MatchState.QUEUED

    async def test_abandon_sets_state(self):
        """_abandon() sets state to ABANDONED."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        await orch._abandon("test error")
        assert orch._state == MatchState.ABANDONED
        db.update_match_status.assert_called_with(MATCH_ID, "abandoned")


# ── Evolution window tests ───────────────────────────────────────────────────

class TestEvolutionWindow:
    async def test_evolution_sends_webhooks_to_both_agents(self):
        """Evolution window sends webhook notifications to both agents."""
        orch = make_orchestrator()
        orch._notify_agent = AsyncMock()
        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            await orch._run_evolution_window(0)

        # Both agents should have been notified
        assert orch._notify_agent.call_count == 2
        call_agents = [call.args[0] for call in orch._notify_agent.call_args_list]
        assert AGENT_A in call_agents
        assert AGENT_B in call_agents

        # Event type should be evolution_window_open
        for call in orch._notify_agent.call_args_list:
            assert call.args[1] == "evolution_window_open"

    async def test_evolution_calls_begin_and_end(self):
        """Evolution window calls begin_evolution_window and end_evolution_window."""
        orch = make_orchestrator()
        orch._notify_agent = AsyncMock()
        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            await orch._run_evolution_window(0)

        assert orch.env.begin_evolution_window.call_count == 2
        assert orch.env.end_evolution_window.call_count == 2


# ── Simulation tests ────────────────────────────────────────────────────────

class TestSimulation:
    async def test_simulation_runs_in_executor(self):
        """Simulation runs in executor (check run_in_executor called)."""
        orch = make_orchestrator()
        with patch("core.orchestrator.match.asyncio.get_event_loop") as mock_loop:
            mock_loop.return_value.run_in_executor = AsyncMock(
                return_value=FakeSimResult()
            )
            await orch._run_simulation(0)
            mock_loop.return_value.run_in_executor.assert_called_once()
            # First arg is executor (None), second is the simulation function
            call_args = mock_loop.return_value.run_in_executor.call_args
            assert call_args.args[0] is None
            assert call_args.args[1] == orch.env.run_simulation

    async def test_simulation_records_to_db(self):
        """Simulation persists round data and genomes to DB."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        with patch("core.orchestrator.match.asyncio.get_event_loop") as mock_loop:
            mock_loop.return_value.run_in_executor = AsyncMock(
                return_value=FakeSimResult()
            )
            await orch._run_simulation(0)

        db.record_round.assert_called_once()
        # Two genomes recorded (one per agent)
        assert db.record_genome.call_count == 2


# ── Webhook failure tests ────────────────────────────────────────────────────

class TestWebhookFailures:
    async def test_webhook_failure_does_not_crash_match(self):
        """Agent webhook failures don't crash the match."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        # Make the HTTP client always raise
        orch._http = MagicMock()
        orch._http.post = AsyncMock(side_effect=Exception("connection refused"))

        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            result = await orch.run()

        # Match should still complete despite webhook failures
        assert result["status"] == "complete"
        assert result["match_id"] == MATCH_ID

    async def test_notify_agent_catches_exceptions(self):
        """_notify_agent swallows exceptions gracefully."""
        orch = make_orchestrator()
        orch._http = MagicMock()
        orch._http.post = AsyncMock(side_effect=Exception("timeout"))

        # Should not raise
        await orch._notify_agent(AGENT_A, "test_event", {"data": "test"})


# ── Finalize tests ───────────────────────────────────────────────────────────

class TestFinalize:
    async def test_finalize_calls_db_complete_match(self):
        """finalize() calls db.complete_match."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._notify_agent = AsyncMock()

        await orch._finalize()

        db.complete_match.assert_called_once()
        call_args = db.complete_match.call_args
        assert call_args.args[0] == MATCH_ID

    async def test_finalize_calls_db_record_elo_update(self):
        """finalize() calls db.record_elo_update for both agents."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._notify_agent = AsyncMock()

        await orch._finalize()

        assert db.record_elo_update.call_count == 2
        elo_agent_ids = [call.args[0] for call in db.record_elo_update.call_args_list]
        assert AGENT_A_ID in elo_agent_ids
        assert AGENT_B_ID in elo_agent_ids

    async def test_finalize_calls_update_agent_elo(self):
        """finalize() calls db.update_agent_elo for both agents."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._notify_agent = AsyncMock()

        await orch._finalize()

        assert db.update_agent_elo.call_count == 2

    async def test_finalize_transitions_to_complete(self):
        """finalize() transitions state to COMPLETE."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._notify_agent = AsyncMock()

        await orch._finalize()

        assert orch._state == MatchState.COMPLETE

    async def test_finalize_notifies_both_agents(self):
        """finalize() sends match_complete webhook to both agents."""
        orch = make_orchestrator()
        orch._notify_agent = AsyncMock()

        await orch._finalize()

        assert orch._notify_agent.call_count == 2
        events = [call.args[1] for call in orch._notify_agent.call_args_list]
        assert all(e == "match_complete" for e in events)


# ── Result dict tests ────────────────────────────────────────────────────────

class TestBuildResult:
    async def test_result_contains_winner_id(self):
        """Result dict contains winner_id."""
        orch = make_orchestrator()
        result = orch._build_result()
        assert "winner_id" in result
        assert result["winner_id"] == AGENT_A_ID

    async def test_result_contains_scores(self):
        """Result dict contains scores."""
        orch = make_orchestrator()
        result = orch._build_result()
        assert "scores" in result
        assert AGENT_A_ID in result["scores"]
        assert AGENT_B_ID in result["scores"]

    async def test_result_contains_match_id(self):
        """Result dict contains match_id."""
        orch = make_orchestrator()
        result = orch._build_result()
        assert result["match_id"] == MATCH_ID

    async def test_result_contains_rounds_played(self):
        """Result dict contains rounds_played."""
        orch = make_orchestrator()
        result = orch._build_result()
        assert "rounds_played" in result


# ── Full run integration test ────────────────────────────────────────────────

class TestFullRun:
    async def test_full_run_without_db(self):
        """Full run completes without a DB."""
        orch = make_orchestrator(db=None)
        orch._notify_agent = AsyncMock()
        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            with patch("core.orchestrator.match.asyncio.get_event_loop") as mock_loop:
                mock_loop.return_value.run_in_executor = AsyncMock(
                    return_value=FakeSimResult()
                )
                result = await orch.run()

        assert result["status"] == "complete"
        assert result["winner_id"] == AGENT_A_ID
        assert result["scores"] is not None

    async def test_full_run_with_db(self):
        """Full run completes with DB persistence."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._notify_agent = AsyncMock()
        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            with patch("core.orchestrator.match.asyncio.get_event_loop") as mock_loop:
                mock_loop.return_value.run_in_executor = AsyncMock(
                    return_value=FakeSimResult()
                )
                result = await orch.run()

        assert result["status"] == "complete"
        # DB should have been called for rounds, elo, etc.
        assert db.complete_match.call_count == 1
        assert db.record_elo_update.call_count == 2
        assert db.record_round.call_count == ROUND_COUNT
        assert db.record_genome.call_count == ROUND_COUNT * 2  # 2 agents per round

    async def test_run_error_produces_abandoned_result(self):
        """run() returns abandoned result on unhandled error."""
        db = make_mock_db()
        orch = make_orchestrator(db=db)
        orch._send_match_invitation = AsyncMock(side_effect=RuntimeError("boom"))

        with patch("core.orchestrator.match.asyncio.sleep", new_callable=AsyncMock):
            result = await orch.run()

        assert result["status"] == "abandoned"
        assert "boom" in result["error"]


# ── Match invitation tests ───────────────────────────────────────────────────

class TestMatchInvitation:
    async def test_invitation_sent_to_both_agents(self):
        """Match invitation is sent to both agents."""
        orch = make_orchestrator()
        orch._notify_agent = AsyncMock()

        await orch._send_match_invitation()

        assert orch._notify_agent.call_count == 2
        events = [call.args[1] for call in orch._notify_agent.call_args_list]
        assert all(e == "match_invitation" for e in events)


# ── Close tests ──────────────────────────────────────────────────────────────

class TestClose:
    async def test_close_closes_http_client(self):
        """close() closes the httpx client."""
        orch = make_orchestrator()
        orch._http = MagicMock()
        orch._http.aclose = AsyncMock()

        await orch.close()

        orch._http.aclose.assert_called_once()
