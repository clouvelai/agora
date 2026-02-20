from __future__ import annotations
from dataclasses import dataclass
from enum import Enum
from typing import Any, Protocol, runtime_checkable


class MatchPhase(str, Enum):
    DRAFT = "draft"
    EVOLUTION = "evolution"
    SIMULATION = "simulation"
    COMPLETE = "complete"


@dataclass
class MCPTool:
    name: str
    description: str
    input_schema: dict


@dataclass
class MCPToolResult:
    success: bool
    data: dict | str | list | None

    @classmethod
    def ok(cls, data: Any = None) -> MCPToolResult:
        return cls(success=True, data=data)

    @classmethod
    def error(cls, message: str) -> MCPToolResult:
        return cls(success=False, data={"error": message})


class ToolUnavailableError(Exception):
    """Raised when a tool is called during a phase that doesn't allow it."""
    def __init__(self, tool_name: str, retry_after: float = 0.0):
        self.tool_name = tool_name
        self.retry_after = retry_after
        super().__init__(f"Tool '{tool_name}' unavailable. Retry after {retry_after:.1f}s")


class GenomeValidationError(Exception):
    """Raised when a genome patch fails validation."""
    def __init__(self, errors: list[str]):
        self.errors = errors
        super().__init__(f"Genome validation failed: {errors}")


class EvolutionBudgetExceeded(Exception):
    """Raised when EP cost exceeds remaining budget."""
    def __init__(self, cost: int, budget: int):
        self.cost = cost
        self.budget = budget
        super().__init__(f"EP cost {cost} exceeds budget {budget}")


@runtime_checkable
class GameEnvironment(Protocol):
    """Protocol for game environments that MCP server wraps."""

    def get_tool_manifest(self) -> list[MCPTool]: ...
    def handle_tool_call(self, tool_name: str, args: dict, agent_id: str) -> MCPToolResult: ...
    def get_state(self, agent_id: str) -> dict: ...
    def get_resource(self, uri: str, agent_id: str) -> str: ...
    def tick(self, dt: float) -> None: ...
    def is_terminal(self) -> tuple[bool, str | None]: ...
