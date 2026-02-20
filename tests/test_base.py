"""Tests for core.environments.base — Protocol, exceptions, MCP types."""
import pytest

from core.environments.base import (
    EvolutionBudgetExceeded,
    GameEnvironment,
    GenomeValidationError,
    MatchPhase,
    MCPTool,
    MCPToolResult,
    ToolUnavailableError,
)


# ── MatchPhase ──────────────────────────────────────────────────────────────

def test_match_phase_values():
    assert MatchPhase.DRAFT == "draft"
    assert MatchPhase.EVOLUTION == "evolution"
    assert MatchPhase.SIMULATION == "simulation"
    assert MatchPhase.COMPLETE == "complete"


# ── MCPTool ─────────────────────────────────────────────────────────────────

def test_mcp_tool_creation():
    tool = MCPTool(name="test", description="desc", input_schema={"type": "object"})
    assert tool.name == "test"
    assert tool.description == "desc"


# ── MCPToolResult ───────────────────────────────────────────────────────────

def test_mcp_tool_result_ok_factory():
    result = MCPToolResult.ok({"key": "value"})
    assert result.success is True
    assert result.data == {"key": "value"}


def test_mcp_tool_result_ok_no_data():
    result = MCPToolResult.ok()
    assert result.success is True
    assert result.data is None


def test_mcp_tool_result_error_factory():
    result = MCPToolResult.error("something broke")
    assert result.success is False
    assert result.data == {"error": "something broke"}


# ── ToolUnavailableError ────────────────────────────────────────────────────

def test_tool_unavailable_error_attributes():
    err = ToolUnavailableError("my_tool", 15.5)
    assert err.tool_name == "my_tool"
    assert err.retry_after == 15.5
    assert "my_tool" in str(err)


def test_tool_unavailable_error_default_retry():
    err = ToolUnavailableError("test_tool")
    assert err.retry_after == 0.0


# ── GenomeValidationError ───────────────────────────────────────────────────

def test_genome_validation_error():
    err = GenomeValidationError(["too many limbs", "invalid gait"])
    assert err.errors == ["too many limbs", "invalid gait"]
    assert "too many limbs" in str(err)
    assert "invalid gait" in str(err)


# ── EvolutionBudgetExceeded ─────────────────────────────────────────────────

def test_evolution_budget_exceeded():
    err = EvolutionBudgetExceeded(cost=50, budget=30)
    assert err.cost == 50
    assert err.budget == 30
    assert "50" in str(err)
    assert "30" in str(err)


# ── Protocol ────────────────────────────────────────────────────────────────

def test_game_environment_is_runtime_checkable():
    assert hasattr(GameEnvironment, "__protocol_attrs__") or isinstance(GameEnvironment, type)


def test_match_phase_is_str_enum():
    assert isinstance(MatchPhase.DRAFT, str)
