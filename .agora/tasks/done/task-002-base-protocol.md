---
id: task-002
round: 1
branch: agent/mcp-server
worktree: ../agora-mcp
depends-on: none
verify: source .venv/bin/activate && pytest tests/test_base.py -v --tb=short
---

# Task 002 — GameEnvironment Base Protocol + Mock + Exceptions

## Objective
Implement `core/environments/base.py` — the Protocol that all game environments
implement, plus supporting types and a MockEnvironment for tests.

## File to Create
`core/environments/base.py`

## Complete Implementation Spec

```python
from __future__ import annotations
from typing import Protocol, runtime_checkable, Any
from enum import Enum
from dataclasses import dataclass

# ── Match phases ──────────────────────────────────────────────────────────────
class MatchPhase(str, Enum):
    DRAFT      = "draft"       # pre-match genome selection
    SIMULATION = "simulation"  # physics running, tools locked
    EVOLUTION  = "evolution"   # tools open, agent can modify genome
    COMPLETE   = "complete"    # match over

# ── Exceptions ────────────────────────────────────────────────────────────────
class ToolUnavailableError(Exception):
    """Raised when a tool is called during the Simulation phase."""
    def __init__(self, tool_name: str, available_in_seconds: float):
        self.tool_name = tool_name
        self.available_in_seconds = available_in_seconds
        super().__init__(
            f"Tool '{tool_name}' unavailable during simulation. "
            f"Available in ~{available_in_seconds:.0f}s."
        )

class GenomeValidationError(Exception):
    """Raised when a proposed genome patch fails validation."""
    def __init__(self, errors: list[str]):
        self.errors = errors
        super().__init__(f"Genome validation failed: {'; '.join(errors)}")

class EvolutionBudgetExceeded(Exception):
    """Raised when EP cost exceeds remaining budget."""
    def __init__(self, cost: int, budget: int):
        self.cost = cost
        self.budget = budget
        super().__init__(f"EP cost {cost} exceeds budget {budget}")

# ── MCP types (minimal, no dependency on mcp package) ────────────────────────
@dataclass
class MCPTool:
    name:        str
    description: str
    input_schema: dict  # JSON Schema

@dataclass 
class MCPToolResult:
    content:  Any    # the returned data (will be JSON-serialized)
    is_error: bool = False
    error_msg: str = ""

    @classmethod
    def ok(cls, content: Any) -> MCPToolResult:
        return cls(content=content)

    @classmethod
    def error(cls, msg: str) -> MCPToolResult:
        return cls(content=None, is_error=True, error_msg=msg)

# ── Protocol ──────────────────────────────────────────────────────────────────
@runtime_checkable
class GameEnvironment(Protocol):

    def get_tool_manifest(self) -> list[MCPTool]:
        """Return MCP tool definitions available to agents."""
        ...

    def handle_tool_call(self, tool_name: str, args: dict) -> MCPToolResult:
        """
        Dispatch a tool call. 
        Raises ToolUnavailableError during SIMULATION phase.
        """
        ...

    def get_state(self, agent_id: str) -> dict:
        """Return current observable state for this agent (respects fog of war)."""
        ...

    def get_resource(self, uri: str, agent_id: str) -> str:
        """Return MCP resource content by URI."""
        ...

    def tick(self, dt: float) -> None:
        """Advance simulation by dt seconds."""
        ...

    def is_terminal(self) -> tuple[bool, str | None]:
        """Return (is_done, winner_agent_id). winner is None for draws."""
        ...

    def get_evolution_prompt(self, agent_id: str) -> str:
        """Return MCP Prompt text injected at evolution window start."""
        ...

    def begin_evolution_window(self, agent_id: str) -> None:
        """Unlock tools, transition phase to EVOLUTION."""
        ...

    def end_evolution_window(self, agent_id: str) -> None:
        """Lock tools, apply committed changes, transition to SIMULATION."""
        ...

    @property
    def phase(self) -> MatchPhase:
        """Current match phase."""
        ...

# ── Mock implementation ───────────────────────────────────────────────────────
class MockEnvironment:
    """
    Deterministic fake environment for testing MCP server and orchestrator
    without requiring PyBullet. All outputs are canned/predictable.
    """

    def __init__(self, agent_ids: list[str] | None = None):
        self._phase = MatchPhase.DRAFT
        self._agent_ids = agent_ids or ["agent-a", "agent-b"]
        self._tick_count = 0
        self._evolution_committed: dict[str, dict] = {}

    @property
    def phase(self) -> MatchPhase:
        return self._phase

    def get_tool_manifest(self) -> list[MCPTool]:
        return [
            MCPTool(
                name="get_round_report",
                description="Get the performance report for a completed round.",
                input_schema={"type": "object", "properties": {"round_id": {"type": "integer"}}, "required": ["round_id"]},
            ),
            MCPTool(
                name="get_character_genome",
                description="Get current character genome.",
                input_schema={"type": "object", "properties": {}},
            ),
            MCPTool(
                name="commit_evolution",
                description="Lock in evolution changes.",
                input_schema={"type": "object", "properties": {}},
            ),
        ]

    def handle_tool_call(self, tool_name: str, args: dict) -> MCPToolResult:
        if self._phase == MatchPhase.SIMULATION:
            raise ToolUnavailableError(tool_name, available_in_seconds=30.0)

        if tool_name == "get_round_report":
            return MCPToolResult.ok({
                "round_id": args.get("round_id", 0),
                "hill_control": {
                    "my_agent": {"ticks": 1840, "pct": 51.1},
                    "opponent":  {"ticks": 1200, "pct": 33.3},
                    "contested": {"ticks": 560,  "pct": 15.6},
                },
                "events": [],
                "energy_usage": {"my_agent": 0.73, "opponent": 0.91},
            })

        if tool_name == "get_character_genome":
            return MCPToolResult.ok({
                "morphology": {"limb_count": 4, "limb_lengths": [1.0, 1.0, 0.8, 0.8],
                               "mass_ratios": [0.3, 0.3, 0.2, 0.2], "joint_stiffness": 0.5},
                "locomotion": {"gait": "quadruped", "speed": 0.5,
                               "hill_aggressiveness": 0.5, "recovery_speed": 0.5},
                "skills": ["sprint", "ground_anchor", None],
                "behavior_weights": {"hill_seek": 0.4, "hill_hold": 0.3,
                                     "opponent_disrupt": 0.2, "self_preserve": 0.1},
            })

        if tool_name == "commit_evolution":
            return MCPToolResult.ok({"committed": True})

        return MCPToolResult.error(f"Unknown tool: {tool_name}")

    def get_state(self, agent_id: str) -> dict:
        return {"agent_id": agent_id, "phase": self._phase.value,
                "tick": self._tick_count, "hill_control_pct": 51.1}

    def get_resource(self, uri: str, agent_id: str) -> str:
        return f'{{"uri": "{uri}", "agent_id": "{agent_id}", "mock": true}}'

    def tick(self, dt: float) -> None:
        self._tick_count += 1

    def is_terminal(self) -> tuple[bool, str | None]:
        return (self._tick_count >= 100, "agent-a" if self._tick_count >= 100 else None)

    def get_evolution_prompt(self, agent_id: str) -> str:
        return f"Mock evolution prompt for {agent_id}. Tick: {self._tick_count}"

    def begin_evolution_window(self, agent_id: str) -> None:
        self._phase = MatchPhase.EVOLUTION

    def end_evolution_window(self, agent_id: str) -> None:
        self._phase = MatchPhase.SIMULATION

assert isinstance(MockEnvironment(), GameEnvironment), "MockEnvironment must satisfy GameEnvironment Protocol"
```

## Test File to Write
`tests/test_base.py` — covering:
- MockEnvironment satisfies GameEnvironment Protocol (isinstance check)
- handle_tool_call raises ToolUnavailableError during SIMULATION phase
- handle_tool_call returns MCPToolResult.ok during EVOLUTION phase
- get_round_report returns expected shape
- get_character_genome returns expected shape
- phase transitions: begin_evolution_window sets EVOLUTION, end sets SIMULATION
- is_terminal returns (False, None) before 100 ticks, (True, "agent-a") after
- ToolUnavailableError has tool_name and available_in_seconds attributes
- MCPToolResult.ok() and MCPToolResult.error() factories

## Done When
```bash
source .venv/bin/activate
pytest tests/test_base.py -v --tb=short
python -c "from core.environments.base import GameEnvironment, MockEnvironment, MatchPhase; e = MockEnvironment(); assert isinstance(e, GameEnvironment); print('OK')"
```
2026-02-20T03:37:14Z — moved to active
COMPLETE: 2026-02-20T03:39:58Z

## REQUEUE 2026-02-20T03:40:22Z
### Verification output:
```
============================= test session starts ==============================
platform darwin -- Python 3.13.1, pytest-9.0.2, pluggy-1.6.0 -- /Users/samuelclark/Desktop/koth/.venv/bin/python3.13
cachedir: .pytest_cache
rootdir: /Users/samuelclark/Desktop/koth
plugins: anyio-4.12.1, asyncio-1.3.0, cov-7.0.0
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=None, asyncio_default_test_loop_scope=function
collecting ... ERROR: file or directory not found: tests/test_base.py

collected 0 items

============================ no tests ran in 0.01s =============================
```
### Fix the above issues and re-submit to .agora/tasks/review/
