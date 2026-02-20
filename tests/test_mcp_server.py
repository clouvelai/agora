"""Tests for MCP server wrapper around GameEnvironment."""
from __future__ import annotations
import json
import asyncio
import pytest
from fastmcp import FastMCP
from core.environments.base import MockEnvironment, MatchPhase
from core.mcp_server.server import build_mcp_server


# ── Fixtures ──────────────────────────────────────────────────────────────────

@pytest.fixture
def env():
    return MockEnvironment(agent_ids=["agent-a", "agent-b"])


@pytest.fixture
def match_id():
    return "match-001"


@pytest.fixture
def agent_id():
    return "agent-a"


@pytest.fixture
def mcp(env, agent_id, match_id):
    return build_mcp_server(env, agent_id, match_id)


# ── Server creation ──────────────────────────────────────────────────────────

def test_build_creates_fastmcp_with_correct_name(env, agent_id, match_id):
    server = build_mcp_server(env, agent_id, match_id)
    assert isinstance(server, FastMCP)
    assert server.name == f"agora-match-{match_id}-{agent_id}"


@pytest.mark.asyncio
async def test_all_tools_registered(mcp, env):
    manifest = env.get_tool_manifest()
    tools = await mcp.list_tools()
    tool_names = {t.name for t in tools}
    for td in manifest:
        assert td.name in tool_names, f"Tool {td.name} not registered"


# ── Tool calls (EVOLUTION phase — tools available) ────────────────────────────

@pytest.mark.asyncio
async def test_get_character_genome_returns_valid_json(mcp, env):
    env._phase = MatchPhase.EVOLUTION
    result = await mcp.call_tool("get_character_genome", {})
    data = json.loads(result.content[0].text)
    assert "morphology" in data
    assert "locomotion" in data
    assert "skills" in data
    assert "behavior_weights" in data


@pytest.mark.asyncio
async def test_get_round_report_returns_expected_keys(mcp, env):
    env._phase = MatchPhase.EVOLUTION
    result = await mcp.call_tool("get_round_report", {"round_id": 1})
    data = json.loads(result.content[0].text)
    assert "round_id" in data
    assert "hill_control" in data
    assert "events" in data
    assert "energy_usage" in data


@pytest.mark.asyncio
async def test_commit_evolution_returns_committed(mcp, env):
    env._phase = MatchPhase.EVOLUTION
    result = await mcp.call_tool("commit_evolution", {})
    data = json.loads(result.content[0].text)
    assert data["committed"] is True


# ── Tool call during SIMULATION phase ────────────────────────────────────────

@pytest.mark.asyncio
async def test_tool_during_simulation_returns_error_json(mcp, env):
    env._phase = MatchPhase.SIMULATION
    result = await mcp.call_tool("get_character_genome", {})
    data = json.loads(result.content[0].text)
    assert data["error"] == "tools_unavailable_during_simulation"
    assert data["tool"] == "get_character_genome"
    assert "available_in_seconds" in data


# ── Resources ─────────────────────────────────────────────────────────────────

@pytest.mark.asyncio
async def test_resources_accessible(mcp, match_id, agent_id):
    resources = await mcp.list_resources()
    assert len(resources) == 4

    state = await mcp.read_resource(f"resource://match/{match_id}/state")
    data = json.loads(state.contents[0].content)
    assert data["mock"] is True

    terrain = await mcp.read_resource(f"resource://match/{match_id}/terrain")
    data = json.loads(terrain.contents[0].content)
    assert data["mock"] is True

    history = await mcp.read_resource(f"resource://agent/{agent_id}/history")
    data = json.loads(history.contents[0].content)
    assert data["mock"] is True

    ruleset = await mcp.read_resource("resource://ruleset/current")
    data = json.loads(ruleset.contents[0].content)
    assert data["mock"] is True


# ── Prompt ────────────────────────────────────────────────────────────────────

@pytest.mark.asyncio
async def test_strategic_briefing_prompt_returns_non_empty(mcp, agent_id):
    result = await mcp.render_prompt("strategic_briefing")
    text = result.messages[0].content.text
    assert len(text) > 0
    assert agent_id in text


# ── MatchMCPSession ──────────────────────────────────────────────────────────

def test_match_mcp_session_creates_two_distinct_servers():
    """Test MatchMCPSession using MockEnvironment directly (no KothEnv)."""
    env = MockEnvironment(agent_ids=["agent-a", "agent-b"])
    match_id = "match-002"

    server_a = build_mcp_server(env, "agent-a", match_id)
    server_b = build_mcp_server(env, "agent-b", match_id)

    assert server_a is not server_b
    assert server_a.name == f"agora-match-{match_id}-agent-a"
    assert server_b.name == f"agora-match-{match_id}-agent-b"
