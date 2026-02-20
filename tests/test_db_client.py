"""Tests for core.db — Supabase DB client layer.

All tests mock the Supabase client so no real network calls are made.
"""
from __future__ import annotations
import uuid
from unittest.mock import MagicMock, patch
import pytest

from core.db import AgoraDB, AgentRow, MatchRow, MatchResult


# ── Helpers ───────────────────────────────────────────────────────────────────

FAKE_URL = "https://fake.supabase.co"
FAKE_KEY = "fake-key"

AGENT_A_ID = str(uuid.uuid4())
AGENT_B_ID = str(uuid.uuid4())
MATCH_ID = str(uuid.uuid4())


def _make_agent_row(*, name: str = "bot-1", elo: float = 1200.0,
                    agent_id: str | None = None) -> dict:
    return {
        "id": agent_id or str(uuid.uuid4()),
        "name": name,
        "owner_handle": "user1",
        "endpoint_url": "http://localhost:8000",
        "model_id": "claude-sonnet-4-20250514",
        "elo": elo,
        "wins": 0,
        "losses": 0,
        "draws": 0,
        "is_active": True,
    }


def _make_match_row(*, match_id: str | None = None) -> dict:
    return {
        "id": match_id or MATCH_ID,
        "agent_a_id": AGENT_A_ID,
        "agent_b_id": AGENT_B_ID,
        "terrain_seed": 42,
        "round_count": 5,
        "ep_budget": 100,
        "status": "queued",
        "winner_id": None,
    }


def _mock_execute(data: list[dict]) -> MagicMock:
    """Return a mock that simulates .execute() returning APIResponse-like object."""
    response = MagicMock()
    response.data = data
    return response


@pytest.fixture
def db(monkeypatch):
    """Create an AgoraDB with a fully mocked Supabase client."""
    mock_client = MagicMock()
    with patch("core.db.create_client", return_value=mock_client):
        instance = AgoraDB(FAKE_URL, FAKE_KEY)
    return instance


# ── Tests ─────────────────────────────────────────────────────────────────────

async def test_register_agent_returns_agent_row(db):
    """register_agent returns AgentRow with correct fields."""
    row = _make_agent_row(name="test-bot")
    db._client.table.return_value.insert.return_value.execute.return_value = (
        _mock_execute([row])
    )

    result = await db.register_agent(
        name="test-bot", owner="user1",
        endpoint_url="http://localhost:8000", model_id="claude-sonnet-4-20250514",
    )

    assert isinstance(result, AgentRow)
    assert result.name == "test-bot"
    assert result.owner_handle == "user1"
    assert result.elo == 1200.0
    assert result.wins == 0
    db._client.table.assert_called_with("agents")


async def test_get_agent_returns_none_when_not_found(db):
    """get_agent returns None when no agent matches."""
    db._client.table.return_value.select.return_value.eq.return_value.execute.return_value = (
        _mock_execute([])
    )

    result = await db.get_agent("nonexistent-id")

    assert result is None


async def test_get_agent_returns_agent_when_found(db):
    """get_agent returns AgentRow when agent exists."""
    agent_id = str(uuid.uuid4())
    row = _make_agent_row(agent_id=agent_id)
    db._client.table.return_value.select.return_value.eq.return_value.execute.return_value = (
        _mock_execute([row])
    )

    result = await db.get_agent(agent_id)

    assert isinstance(result, AgentRow)
    assert str(result.id) == agent_id


async def test_create_match_returns_match_row(db):
    """create_match returns MatchRow with correct fields."""
    row = _make_match_row()
    db._client.table.return_value.insert.return_value.execute.return_value = (
        _mock_execute([row])
    )

    result = await db.create_match(
        agent_a_id=AGENT_A_ID, agent_b_id=AGENT_B_ID,
        terrain_seed=42, round_count=5, ep_budget=100,
    )

    assert isinstance(result, MatchRow)
    assert result.status == "queued"
    assert result.terrain_seed == 42
    assert result.round_count == 5
    assert result.ep_budget == 100
    assert result.winner_id is None


async def test_record_round_stores_correct_percentages(db):
    """record_round calculates and stores correct control percentages."""
    db._client.table.return_value.insert.return_value.execute.return_value = (
        _mock_execute([{}])
    )

    await db.record_round(
        match_id=MATCH_ID, round_num=1,
        agent_a_ticks=60, agent_b_ticks=30,
        contested_ticks=10, report={"events": []},
    )

    # Verify the insert was called with correct percentages
    call_args = db._client.table.return_value.insert.call_args
    inserted = call_args[0][0]
    assert inserted["agent_a_control_pct"] == 60.0  # 60/100 * 100
    assert inserted["agent_b_control_pct"] == 30.0  # 30/100 * 100
    assert inserted["agent_a_control_ticks"] == 60
    assert inserted["agent_b_control_ticks"] == 30
    assert inserted["contested_ticks"] == 10
    assert inserted["round_num"] == 1


async def test_complete_match_sets_status_complete(db):
    """complete_match sets status to 'complete' and stores control percentages."""
    db._client.table.return_value.update.return_value.eq.return_value.execute.return_value = (
        _mock_execute([{}])
    )

    winner_id = uuid.UUID(AGENT_A_ID)
    result = MatchResult(
        winner_id=winner_id,
        agent_a_control_pct=65.0,
        agent_b_control_pct=35.0,
    )

    await db.complete_match(match_id=MATCH_ID, result=result)

    call_args = db._client.table.return_value.update.call_args
    updated = call_args[0][0]
    assert updated["status"] == "complete"
    assert updated["winner_id"] == str(winner_id)
    assert updated["agent_a_total_control_pct"] == 65.0
    assert updated["agent_b_total_control_pct"] == 35.0
    assert "completed_at" in updated


async def test_get_leaderboard_returns_ordered_list(db):
    """get_leaderboard returns list of AgentRows ordered by elo desc."""
    rows = [
        _make_agent_row(name="top-bot", elo=1500.0),
        _make_agent_row(name="mid-bot", elo=1300.0),
        _make_agent_row(name="low-bot", elo=1100.0),
    ]
    chain = db._client.table.return_value.select.return_value
    chain.eq.return_value.order.return_value.limit.return_value.execute.return_value = (
        _mock_execute(rows)
    )

    result = await db.get_leaderboard(limit=3)

    assert len(result) == 3
    assert all(isinstance(r, AgentRow) for r in result)
    # The mock returns them in the order we provide (which simulates DB ordering)
    assert result[0].name == "top-bot"
    assert result[0].elo == 1500.0
    assert result[1].name == "mid-bot"
    assert result[2].name == "low-bot"
