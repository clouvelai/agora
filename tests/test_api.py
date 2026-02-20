"""Tests for api/main.py — FastAPI REST layer.

All tests mock the DB and external HTTP calls so no real network calls are made.
"""
from __future__ import annotations
import sys
import uuid
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

# Mock supabase/postgrest before importing anything that touches them
if "supabase" not in sys.modules:
    sys.modules["supabase"] = MagicMock()
    sys.modules["postgrest"] = MagicMock()

from fastapi.testclient import TestClient
from core.db import AgoraDB, AgentRow, MatchRow
from api.main import app, get_db, _match_queue, _active_matches


# ── Helpers ───────────────────────────────────────────────────────────────────

AGENT_A_ID = str(uuid.uuid4())
AGENT_B_ID = str(uuid.uuid4())
MATCH_ID = str(uuid.uuid4())


def _make_agent_row(*, name: str = "bot-1", elo: float = 1200.0,
                    agent_id: str | None = None) -> AgentRow:
    return AgentRow(
        id=uuid.UUID(agent_id or str(uuid.uuid4())),
        name=name,
        owner_handle="user1",
        endpoint_url="http://localhost:9000",
        model_id="claude-sonnet-4-20250514",
        elo=elo,
        wins=0,
        losses=0,
        draws=0,
        is_active=True,
    )


def _make_match_row(*, match_id: str | None = None) -> MatchRow:
    return MatchRow(
        id=uuid.UUID(match_id or MATCH_ID),
        agent_a_id=uuid.UUID(AGENT_A_ID),
        agent_b_id=uuid.UUID(AGENT_B_ID),
        terrain_seed=42,
        round_count=5,
        ep_budget=50,
        status="queued",
        winner_id=None,
    )


def _mock_db() -> MagicMock:
    """Create a mock AgoraDB with all required async methods."""
    db = MagicMock(spec=AgoraDB)
    db.register_agent = AsyncMock()
    db.get_agent = AsyncMock()
    db.get_agent_by_name = AsyncMock()
    db.get_leaderboard = AsyncMock()
    db.create_match = AsyncMock()
    db.update_match_status = AsyncMock()
    db.complete_match = AsyncMock()
    db.update_agent_elo = AsyncMock()
    db.record_elo_update = AsyncMock()
    db.record_round = AsyncMock()
    db.record_genome = AsyncMock()
    return db


@pytest.fixture(autouse=True)
def clear_state():
    """Clear in-memory state between tests."""
    _match_queue.clear()
    _active_matches.clear()
    yield
    _match_queue.clear()
    _active_matches.clear()


@pytest.fixture
def mock_db():
    db = _mock_db()
    app.dependency_overrides[get_db] = lambda: db
    yield db
    app.dependency_overrides.pop(get_db, None)


@pytest.fixture
def client(mock_db):
    return TestClient(app)


# ── Health ────────────────────────────────────────────────────────────────────

class TestHealth:
    def test_health_returns_200(self, client):
        """GET /health returns 200 with status ok."""
        resp = client.get("/health")
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "ok"
        assert data["active_matches"] == 0


# ── Agent Registration ────────────────────────────────────────────────────────

class TestRegisterAgent:
    def test_register_with_reachable_endpoint(self, client, mock_db):
        """POST /agents/register with valid reachable endpoint registers agent."""
        import httpx as _httpx

        agent = _make_agent_row(name="test-bot")
        mock_db.register_agent.return_value = agent

        mock_resp = MagicMock()
        mock_resp.status_code = 200

        mock_client_instance = AsyncMock()
        mock_client_instance.get = AsyncMock(return_value=mock_resp)
        mock_client_instance.__aenter__ = AsyncMock(return_value=mock_client_instance)
        mock_client_instance.__aexit__ = AsyncMock(return_value=False)

        with patch.object(_httpx, "AsyncClient", return_value=mock_client_instance):
            resp = client.post("/agents/register", json={
                "name": "test-bot",
                "owner_handle": "user1",
                "endpoint_url": "http://localhost:9000",
                "model_id": "claude-sonnet-4-20250514",
            })

        assert resp.status_code == 200
        data = resp.json()
        assert data["name"] == "test-bot"
        assert "agent_id" in data
        assert "elo" in data

    def test_register_with_unreachable_endpoint(self, client, mock_db):
        """POST /agents/register with unreachable endpoint returns 400."""
        import httpx as _httpx

        mock_client_instance = AsyncMock()
        mock_client_instance.get = AsyncMock(
            side_effect=_httpx.ConnectError("Connection refused")
        )
        mock_client_instance.__aenter__ = AsyncMock(return_value=mock_client_instance)
        mock_client_instance.__aexit__ = AsyncMock(return_value=False)

        with patch.object(_httpx, "AsyncClient", return_value=mock_client_instance):
            resp = client.post("/agents/register", json={
                "name": "test-bot",
                "owner_handle": "user1",
                "endpoint_url": "http://localhost:9999",
                "model_id": "unknown",
            })

        assert resp.status_code == 400
        assert "Cannot reach agent endpoint" in resp.json()["detail"]


# ── Leaderboard ───────────────────────────────────────────────────────────────

class TestLeaderboard:
    def test_leaderboard_returns_agents(self, client, mock_db):
        """GET /leaderboard returns list of agents."""
        agents = [
            _make_agent_row(name="top-bot", elo=1500.0),
            _make_agent_row(name="mid-bot", elo=1300.0),
        ]
        mock_db.get_leaderboard.return_value = agents

        resp = client.get("/leaderboard")
        assert resp.status_code == 200
        data = resp.json()
        assert "agents" in data
        assert len(data["agents"]) == 2
        assert data["agents"][0]["name"] == "top-bot"
        assert data["agents"][1]["name"] == "mid-bot"


# ── Ranked Queue ──────────────────────────────────────────────────────────────

class TestQueueRanked:
    def test_queue_ranked_adds_to_queue_if_empty(self, client, mock_db):
        """POST /queue/ranked adds agent to queue when queue is empty."""
        agent = _make_agent_row(name="queued-bot", agent_id=AGENT_A_ID)
        mock_db.get_agent.return_value = agent

        resp = client.post("/queue/ranked", json={"agent_id": AGENT_A_ID})
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "queued"
        assert data["position"] == 1
        assert len(_match_queue) == 1

    def test_queue_ranked_triggers_match_if_opponent_in_queue(self, client, mock_db):
        """POST /queue/ranked triggers match if opponent already in queue."""
        agent_a = _make_agent_row(name="agent-a", agent_id=AGENT_A_ID)
        agent_b = _make_agent_row(name="agent-b", agent_id=AGENT_B_ID)
        match_row = _make_match_row()

        # Pre-populate queue with agent A
        _match_queue.append({"agent_id": AGENT_A_ID, "elo": 1200.0})

        # Agent B joins — should match
        mock_db.get_agent.side_effect = [agent_b, agent_a]
        mock_db.create_match.return_value = match_row

        with patch("api.main._run_match", new_callable=AsyncMock):
            resp = client.post("/queue/ranked", json={"agent_id": AGENT_B_ID})
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "matched"
        assert "match_id" in data
        assert data["opponent_name"] == "agent-a"
        assert len(_match_queue) == 0

    def test_queue_ranked_agent_not_found(self, client, mock_db):
        """POST /queue/ranked with unknown agent_id returns 404."""
        mock_db.get_agent.return_value = None

        resp = client.post("/queue/ranked", json={"agent_id": "nonexistent"})
        assert resp.status_code == 404


# ── Match Status ──────────────────────────────────────────────────────────────

class TestMatchStatus:
    def test_get_match_returns_state_for_active_match(self, client):
        """GET /matches/{id} returns state for active match."""
        mock_orch = MagicMock()
        mock_orch._state = MagicMock()
        mock_orch._state.value = "running"
        mock_orch.env._aggregate_scores.return_value = {
            "agent-a": {"total_control_pct": 55.0, "rounds_won": 2},
            "agent-b": {"total_control_pct": 45.0, "rounds_won": 1},
        }
        _active_matches["test-match-123"] = mock_orch

        resp = client.get("/matches/test-match-123")
        assert resp.status_code == 200
        data = resp.json()
        assert data["match_id"] == "test-match-123"
        assert data["state"] == "running"
        assert "scores" in data

    def test_get_match_returns_not_found_for_unknown_match(self, client):
        """GET /matches/{id} returns not_found state for unknown match."""
        resp = client.get("/matches/nonexistent")
        assert resp.status_code == 200
        data = resp.json()
        assert data["state"] == "not_found"
