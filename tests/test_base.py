"""Tests for core.environments.base — Protocol, exceptions, MCP types, MockEnvironment."""
import pytest

from core.environments.base import (
    EvolutionBudgetExceeded,
    GameEnvironment,
    GenomeValidationError,
    MatchPhase,
    MCPTool,
    MCPToolResult,
    MockEnvironment,
    ToolUnavailableError,
)


# ── Protocol conformance ─────────────────────────────────────────────────────

def test_mock_satisfies_protocol():
    env = MockEnvironment()
    assert isinstance(env, GameEnvironment)


# ── Phase transitions ────────────────────────────────────────────────────────

def test_initial_phase_is_draft():
    env = MockEnvironment()
    assert env.phase == MatchPhase.DRAFT


def test_begin_evolution_window_sets_evolution():
    env = MockEnvironment()
    env.begin_evolution_window("agent-a")
    assert env.phase == MatchPhase.EVOLUTION


def test_end_evolution_window_sets_simulation():
    env = MockEnvironment()
    env.begin_evolution_window("agent-a")
    env.end_evolution_window("agent-a")
    assert env.phase == MatchPhase.SIMULATION


# ── Tool calls ───────────────────────────────────────────────────────────────

def test_handle_tool_call_raises_during_simulation():
    env = MockEnvironment()
    env.begin_evolution_window("agent-a")
    env.end_evolution_window("agent-a")  # now in SIMULATION
    with pytest.raises(ToolUnavailableError) as exc_info:
        env.handle_tool_call("get_character_genome", {})
    assert exc_info.value.tool_name == "get_character_genome"
    assert exc_info.value.available_in_seconds == 30.0


def test_handle_tool_call_ok_during_evolution():
    env = MockEnvironment()
    env.begin_evolution_window("agent-a")
    result = env.handle_tool_call("get_character_genome", {})
    assert isinstance(result, MCPToolResult)
    assert result.is_error is False


def test_get_round_report_shape():
    env = MockEnvironment()
    result = env.handle_tool_call("get_round_report", {"round_id": 5})
    assert result.is_error is False
    data = result.content
    assert data["round_id"] == 5
    assert "hill_control" in data
    assert "my_agent" in data["hill_control"]
    assert "ticks" in data["hill_control"]["my_agent"]
    assert "pct" in data["hill_control"]["my_agent"]
    assert "events" in data
    assert "energy_usage" in data


def test_get_character_genome_shape():
    env = MockEnvironment()
    result = env.handle_tool_call("get_character_genome", {})
    assert result.is_error is False
    genome = result.content
    assert "morphology" in genome
    assert "locomotion" in genome
    assert "skills" in genome
    assert "behavior_weights" in genome
    morph = genome["morphology"]
    assert morph["limb_count"] == 4
    assert len(morph["limb_lengths"]) == 4


def test_unknown_tool_returns_error():
    env = MockEnvironment()
    result = env.handle_tool_call("nonexistent_tool", {})
    assert result.is_error is True
    assert "Unknown tool" in result.error_msg


# ── is_terminal ──────────────────────────────────────────────────────────────

def test_is_terminal_false_before_100_ticks():
    env = MockEnvironment()
    done, winner = env.is_terminal()
    assert done is False
    assert winner is None


def test_is_terminal_true_after_100_ticks():
    env = MockEnvironment()
    for _ in range(100):
        env.tick(1.0)
    done, winner = env.is_terminal()
    assert done is True
    assert winner == "agent-a"


# ── ToolUnavailableError attributes ─────────────────────────────────────────

def test_tool_unavailable_error_attributes():
    err = ToolUnavailableError("my_tool", 15.5)
    assert err.tool_name == "my_tool"
    assert err.available_in_seconds == 15.5
    assert "my_tool" in str(err)
    assert "16" in str(err)  # 15.5 rounds to 16 with :.0f format


# ── MCPToolResult factories ─────────────────────────────────────────────────

def test_mcp_tool_result_ok_factory():
    result = MCPToolResult.ok({"key": "value"})
    assert result.content == {"key": "value"}
    assert result.is_error is False
    assert result.error_msg == ""


def test_mcp_tool_result_error_factory():
    result = MCPToolResult.error("something broke")
    assert result.content is None
    assert result.is_error is True
    assert result.error_msg == "something broke"


# ── Additional exception tests ───────────────────────────────────────────────

def test_genome_validation_error():
    err = GenomeValidationError(["too many limbs", "invalid gait"])
    assert err.errors == ["too many limbs", "invalid gait"]
    assert "too many limbs" in str(err)
    assert "invalid gait" in str(err)


def test_evolution_budget_exceeded():
    err = EvolutionBudgetExceeded(cost=50, budget=30)
    assert err.cost == 50
    assert err.budget == 30
    assert "50" in str(err)
    assert "30" in str(err)


# ── get_tool_manifest ────────────────────────────────────────────────────────

def test_get_tool_manifest_returns_mcp_tools():
    env = MockEnvironment()
    tools = env.get_tool_manifest()
    assert len(tools) == 3
    assert all(isinstance(t, MCPTool) for t in tools)
    names = {t.name for t in tools}
    assert names == {"get_round_report", "get_character_genome", "commit_evolution"}


# ── get_state / get_resource / get_evolution_prompt ──────────────────────────

def test_get_state():
    env = MockEnvironment()
    state = env.get_state("agent-a")
    assert state["agent_id"] == "agent-a"
    assert state["phase"] == "draft"
    assert state["tick"] == 0


def test_get_resource():
    env = MockEnvironment()
    resource = env.get_resource("arena://map", "agent-a")
    assert "arena://map" in resource
    assert "agent-a" in resource


def test_get_evolution_prompt():
    env = MockEnvironment()
    prompt = env.get_evolution_prompt("agent-b")
    assert "agent-b" in prompt
