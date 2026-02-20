#!/usr/bin/env bash
# =============================================================================
# AGORA — Seed ALL task files across all build rounds
#
# Round 1 tasks → .agora/tasks/pending/   (ready to pick up immediately)
# Round 2+ tasks → .agora/tasks/blocked/  (promoted to pending when deps merge)
#
# Each task file has a "Depends-On:" header listing blocking task IDs.
# The ralph loop reads this and promotes tasks automatically.
# =============================================================================

mkdir -p .agora/tasks/{pending,blocked,active,review,done}

echo "Seeding all task files..."

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 1 — No dependencies (all start in pending/)
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/pending/task-001-genome-schema.md << 'EOF'
---
id: task-001
round: 1
branch: agent/physics
worktree: ../agora-physics
depends-on: none
verify: source .venv/bin/activate && pytest tests/test_genome.py -v --tb=short
---

# Task 001 — Character Genome: Pydantic Schema + Validator

## Objective
Implement `core/environments/koth/genome.py` — the Pydantic v2 schema for
`CharacterGenome` and its validator. This is the foundational contract that
the physics engine, MCP server, and orchestrator all depend on. Get this right.

## File to Create
`core/environments/koth/genome.py`

## Complete Implementation Spec

```python
from __future__ import annotations
from typing import Literal
from pydantic import BaseModel, model_validator, field_validator
from enum import Enum

# ── Skill registry ────────────────────────────────────────────────────────────
class SkillId(str, Enum):
    SHIELD_BURST  = "shield_burst"   # 8 EP to unlock
    SPRINT        = "sprint"         # 6 EP
    GROUND_ANCHOR = "ground_anchor"  # 10 EP
    QUAKE         = "quake"          # 12 EP
    LEECH         = "leech"          # 14 EP (not in starter set)
    ROLLER_FORM   = "roller_form"    # 20 EP (not in starter set)

STARTER_SKILLS = {SkillId.SHIELD_BURST, SkillId.SPRINT, SkillId.GROUND_ANCHOR, SkillId.QUAKE}
SKILL_EP_COSTS = {
    SkillId.SHIELD_BURST:  8,
    SkillId.SPRINT:        6,
    SkillId.GROUND_ANCHOR: 10,
    SkillId.QUAKE:         12,
    SkillId.LEECH:         14,
    SkillId.ROLLER_FORM:   20,
}
SKILL_SLOTS = 3

# ── Sub-schemas ───────────────────────────────────────────────────────────────
class GaitType(str, Enum):
    STANCE    = "stance"
    BIPEDAL   = "bipedal"
    QUADRUPED = "quadruped"
    CRAWLER   = "crawler"

class Morphology(BaseModel):
    limb_count:      int         # 2–8
    limb_lengths:    list[float] # len == limb_count, each 0.3–2.0m
    mass_ratios:     list[float] # len == limb_count, must sum to 1.0 ±0.001
    joint_stiffness: float       # 0.1–1.0

    @model_validator(mode='after')
    def validate_limb_consistency(self):
        if len(self.limb_lengths) != self.limb_count:
            raise ValueError(f"limb_lengths length {len(self.limb_lengths)} != limb_count {self.limb_count}")
        if len(self.mass_ratios) != self.limb_count:
            raise ValueError(f"mass_ratios length {len(self.mass_ratios)} != limb_count {self.limb_count}")
        total = sum(self.mass_ratios)
        if abs(total - 1.0) > 0.001:
            raise ValueError(f"mass_ratios must sum to 1.0, got {total:.4f}")
        for i, length in enumerate(self.limb_lengths):
            if not (0.3 <= length <= 2.0):
                raise ValueError(f"limb_lengths[{i}]={length} out of range [0.3, 2.0]")
        if not (0.1 <= self.joint_stiffness <= 1.0):
            raise ValueError(f"joint_stiffness={self.joint_stiffness} out of range [0.1, 1.0]")
        if not (2 <= self.limb_count <= 8):
            raise ValueError(f"limb_count={self.limb_count} out of range [2, 8]")
        return self

class Locomotion(BaseModel):
    gait:                GaitType
    speed:               float  # 0.0–1.0
    hill_aggressiveness: float  # 0.0–1.0
    recovery_speed:      float  # 0.0–1.0

    @model_validator(mode='after')
    def validate_ranges(self):
        for field, val in [('speed', self.speed),
                           ('hill_aggressiveness', self.hill_aggressiveness),
                           ('recovery_speed', self.recovery_speed)]:
            if not (0.0 <= val <= 1.0):
                raise ValueError(f"{field}={val} out of range [0.0, 1.0]")
        return self

class BehaviorWeights(BaseModel):
    hill_seek:        float
    hill_hold:        float
    opponent_disrupt: float
    self_preserve:    float

    @model_validator(mode='after')
    def validate_sum(self):
        total = self.hill_seek + self.hill_hold + self.opponent_disrupt + self.self_preserve
        if abs(total - 1.0) > 0.001:
            raise ValueError(f"behavior_weights must sum to 1.0, got {total:.4f}")
        for field, val in [('hill_seek', self.hill_seek), ('hill_hold', self.hill_hold),
                           ('opponent_disrupt', self.opponent_disrupt), ('self_preserve', self.self_preserve)]:
            if val < 0.0:
                raise ValueError(f"{field} cannot be negative")
        return self

# ── Root schema ───────────────────────────────────────────────────────────────
class CharacterGenome(BaseModel):
    morphology:       Morphology
    locomotion:       Locomotion
    skills:           list[SkillId | None]  # exactly SKILL_SLOTS entries
    behavior_weights: BehaviorWeights

    @field_validator('skills')
    @classmethod
    def validate_skills(cls, v):
        if len(v) != SKILL_SLOTS:
            raise ValueError(f"skills must have exactly {SKILL_SLOTS} slots, got {len(v)}")
        return v

    @classmethod
    def default(cls) -> CharacterGenome:
        """Returns a valid balanced starter genome."""
        return cls(
            morphology=Morphology(
                limb_count=4,
                limb_lengths=[1.0, 1.0, 0.8, 0.8],
                mass_ratios=[0.3, 0.3, 0.2, 0.2],
                joint_stiffness=0.5,
            ),
            locomotion=Locomotion(
                gait=GaitType.QUADRUPED,
                speed=0.5,
                hill_aggressiveness=0.5,
                recovery_speed=0.5,
            ),
            skills=[SkillId.SPRINT, SkillId.GROUND_ANCHOR, None],
            behavior_weights=BehaviorWeights(
                hill_seek=0.4, hill_hold=0.3,
                opponent_disrupt=0.2, self_preserve=0.1,
            ),
        )

# ── Validation result (used by GenomeValidator) ───────────────────────────────
from dataclasses import dataclass, field as dc_field

@dataclass
class ValidationResult:
    valid:     bool
    errors:    list[str]
    ep_cost:   int
    projected: CharacterGenome | None  # None if invalid

# ── Genome validator (handles patch + EP budget) ──────────────────────────────
class GenomeValidator:
    """Validates genome patches against EP budget and produces ValidationResult."""

    def validate_patch(
        self,
        current: CharacterGenome,
        patch: dict,
        ep_budget: int,
    ) -> ValidationResult:
        """
        Merge patch into current genome, validate the result, calculate EP cost.
        
        EP cost rules:
        - Unlocking a new skill: SKILL_EP_COSTS[skill]
        - Changing gait: 5 EP
        - Changing limb_count: 3 EP per limb added, 1 EP per limb removed
        - Numeric parameter changes: 1 EP per parameter modified
        - Removing a skill: free
        """
        errors = []
        ep_cost = 0

        # Merge patch into current genome dict
        current_dict = current.model_dump()
        merged = self._deep_merge(current_dict, patch)

        # Calculate EP costs before validation
        ep_cost = self._calculate_ep_cost(current, patch)

        if ep_cost > ep_budget:
            errors.append(f"EP cost {ep_cost} exceeds budget {ep_budget}")

        # Validate merged genome
        try:
            projected = CharacterGenome.model_validate(merged)
        except Exception as e:
            errors.append(f"Invalid genome after patch: {e}")
            projected = None

        if errors:
            return ValidationResult(valid=False, errors=errors, ep_cost=ep_cost, projected=None)

        return ValidationResult(valid=True, errors=[], ep_cost=ep_cost, projected=projected)

    def _deep_merge(self, base: dict, patch: dict) -> dict:
        result = base.copy()
        for k, v in patch.items():
            if isinstance(v, dict) and k in result and isinstance(result[k], dict):
                result[k] = self._deep_merge(result[k], v)
            else:
                result[k] = v
        return result

    def _calculate_ep_cost(self, current: CharacterGenome, patch: dict) -> int:
        cost = 0
        current_skills = set(s for s in current.skills if s is not None)

        if 'skills' in patch:
            new_skills = set(s for s in patch['skills'] if s is not None)
            for new_skill in new_skills - current_skills:
                cost += SKILL_EP_COSTS.get(SkillId(new_skill), 10)

        if 'locomotion' in patch:
            loco_patch = patch['locomotion']
            if 'gait' in loco_patch and loco_patch['gait'] != current.locomotion.gait.value:
                cost += 5
            for param in ['speed', 'hill_aggressiveness', 'recovery_speed']:
                if param in loco_patch:
                    cost += 1

        if 'morphology' in patch:
            morph_patch = patch['morphology']
            if 'limb_count' in morph_patch:
                delta = morph_patch['limb_count'] - current.morphology.limb_count
                cost += max(0, delta) * 3 + max(0, -delta) * 1
            for param in ['limb_lengths', 'mass_ratios', 'joint_stiffness']:
                if param in morph_patch:
                    cost += 1

        if 'behavior_weights' in patch:
            for param in patch['behavior_weights']:
                cost += 1

        return cost
```

## Test File to Write
`tests/test_genome.py` — minimum 12 test cases covering:
- Valid default genome instantiates without error
- mass_ratios sum != 1.0 raises ValidationError
- mass_ratios length != limb_count raises ValidationError
- limb_lengths length != limb_count raises ValidationError
- limb_length out of range [0.3, 2.0] raises ValidationError
- joint_stiffness out of range raises ValidationError
- behavior_weights sum != 1.0 raises ValidationError
- skills list length != 3 raises ValidationError
- Invalid skill name raises ValidationError
- GenomeValidator: valid patch within budget → ValidationResult(valid=True)
- GenomeValidator: patch exceeding EP budget → ValidationResult(valid=False)
- GenomeValidator: skill unlock costs calculated correctly
- GenomeValidator: gait change costs 5 EP
- CharacterGenome.default() returns valid genome

## Done When
```bash
source .venv/bin/activate
pytest tests/test_genome.py -v --tb=short  # all pass
python -c "from core.environments.koth.genome import CharacterGenome; g = CharacterGenome.default(); print('OK:', g.locomotion.gait)"
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/pending/task-002-base-protocol.md << 'EOF'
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
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/pending/task-003-test-scaffold.md << 'EOF'
---
id: task-003
round: 1
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: none
verify: source .venv/bin/activate && pytest --co -q 2>&1 | tail -5
---

# Task 003 — Test Scaffold + Project Config

## Objective
Set up `pyproject.toml`, `conftest.py`, fixture files, and `Makefile`.
This task has no application logic — pure project infrastructure.

## Files to Create

### `pyproject.toml`
```toml
[build-system]
requires = ["setuptools>=68", "wheel"]
build-backend = "setuptools.backends.legacy:build"

[project]
name = "agora"
version = "0.1.0"
requires-python = ">=3.11"

[tool.pytest.ini_options]
asyncio_mode = "auto"
testpaths = ["tests"]
addopts = "-v --tb=short"
filterwarnings = ["ignore::DeprecationWarning"]

[tool.coverage.run]
source = ["core", "api", "discord_bot"]
omit = ["tests/*", ".venv/*", "reference_agent/*"]

[tool.ruff]
line-length = 100
target-version = "py311"
```

### `conftest.py` (repo root)
```python
import pytest
import json
from pathlib import Path

FIXTURES_DIR = Path("tests/fixtures")

@pytest.fixture
def valid_genome_dict():
    """A valid CharacterGenome as a plain dict (no imports required)."""
    return {
        "morphology": {
            "limb_count": 4,
            "limb_lengths": [1.0, 1.0, 0.8, 0.8],
            "mass_ratios": [0.3, 0.3, 0.2, 0.2],
            "joint_stiffness": 0.5,
        },
        "locomotion": {
            "gait": "quadruped",
            "speed": 0.5,
            "hill_aggressiveness": 0.5,
            "recovery_speed": 0.5,
        },
        "skills": ["sprint", "ground_anchor", None],
        "behavior_weights": {
            "hill_seek": 0.4,
            "hill_hold": 0.3,
            "opponent_disrupt": 0.2,
            "self_preserve": 0.1,
        },
    }

@pytest.fixture
def round_report_sample():
    return json.loads((FIXTURES_DIR / "round_report_sample.json").read_text())

@pytest.fixture
def match_invitation_sample():
    return json.loads((FIXTURES_DIR / "match_invitation_sample.json").read_text())

@pytest.fixture
def mock_env():
    """MockEnvironment instance (requires task-002 to be merged)."""
    try:
        from core.environments.base import MockEnvironment
        return MockEnvironment(agent_ids=["agent-a", "agent-b"])
    except ImportError:
        pytest.skip("core.environments.base not yet available")
```

### `tests/fixtures/valid_genome.json`
A valid CharacterGenome JSON matching the schema from task-001.
```json
{
  "morphology": {
    "limb_count": 4,
    "limb_lengths": [1.0, 1.0, 0.8, 0.8],
    "mass_ratios": [0.3, 0.3, 0.2, 0.2],
    "joint_stiffness": 0.5
  },
  "locomotion": {
    "gait": "quadruped",
    "speed": 0.5,
    "hill_aggressiveness": 0.5,
    "recovery_speed": 0.5
  },
  "skills": ["sprint", "ground_anchor", null],
  "behavior_weights": {
    "hill_seek": 0.4,
    "hill_hold": 0.3,
    "opponent_disrupt": 0.2,
    "self_preserve": 0.1
  }
}
```

### `tests/fixtures/round_report_sample.json`
Matches PRD Section 7.2 schema exactly.
```json
{
  "round_id": 2,
  "duration_ticks": 3600,
  "hill_control": {
    "my_agent": {"ticks": 1840, "pct": 51.1},
    "opponent":  {"ticks": 1200, "pct": 33.3},
    "contested": {"ticks": 560,  "pct": 15.6}
  },
  "events": [
    {"tick": 120, "type": "skill_activated", "skill": "sprint", "agent": "my_agent"},
    {"tick": 340, "type": "knockback", "source": "opponent", "displacement_m": 2.4},
    {"tick": 890, "type": "hill_captured", "agent": "my_agent"}
  ],
  "energy_usage": {"my_agent": 0.73, "opponent": 0.91},
  "genome_snapshot": {}
}
```

### `tests/fixtures/match_invitation_sample.json`
```json
{
  "match_id": "550e8400-e29b-41d4-a716-446655440000",
  "opponent_id": "agent-456",
  "terrain_seed": 42,
  "round_count": 5,
  "ep_budget_per_round": 50,
  "mcp_server_url": "http://localhost:9000/mcp",
  "evolution_window_seconds": 120,
  "simulation_duration_seconds": 60
}
```

### `Makefile`
```makefile
.PHONY: test test-cov lint run-api run-bot clean

test:
	source .venv/bin/activate && pytest

test-cov:
	source .venv/bin/activate && pytest --cov --cov-report=term-missing

lint:
	source .venv/bin/activate && ruff check . || true
	source .venv/bin/activate && mypy core/ || true

run-api:
	source .venv/bin/activate && uvicorn api.main:app --reload

run-bot:
	source .venv/bin/activate && python discord_bot/bot.py

clean:
	find . -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
	find . -name "*.pyc" -delete 2>/dev/null || true
```

## Done When
```bash
source .venv/bin/activate && pytest --co -q 2>&1 | tail -5
# Should show "no tests ran" or collect without import errors
ls tests/fixtures/valid_genome.json tests/fixtures/round_report_sample.json tests/fixtures/match_invitation_sample.json
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/pending/task-004-infra-config.md << 'EOF'
---
id: task-004
round: 1
branch: agent/frontend
worktree: ../agora-frontend
depends-on: none
verify: docker compose build --quiet 2>&1 | grep -E "built|error" | tail -3
---

# Task 004 — Infrastructure Config (Supabase Schema + Docker + Railway)

## Objective
All infrastructure-as-config files. No application logic.

## Files to Create

### `scripts/supabase_schema.sql`
Complete schema for all 5 tables from PRD Section 7.3.
Include: table definitions, FK constraints, RLS policies, and indexes.

```sql
-- Enable UUID extension
create extension if not exists "pgcrypto";

-- ── agents ───────────────────────────────────────────────────────────────────
create table if not exists agents (
  id            uuid primary key default gen_random_uuid(),
  name          text not null unique,
  owner_handle  text not null,
  endpoint_url  text not null,
  model_id      text not null default 'unknown',
  elo           numeric not null default 1200,
  elo_confidence numeric not null default 0,
  wins          integer not null default 0,
  losses        integer not null default 0,
  draws         integer not null default 0,
  is_active     boolean not null default true,
  registered_at timestamptz not null default now(),
  last_match_at timestamptz
);

create index if not exists agents_elo_idx on agents (elo desc);
create index if not exists agents_active_idx on agents (is_active) where is_active = true;

-- ── matches ──────────────────────────────────────────────────────────────────
create table if not exists matches (
  id            uuid primary key default gen_random_uuid(),
  agent_a_id    uuid not null references agents(id),
  agent_b_id    uuid not null references agents(id),
  terrain_seed  integer not null,
  round_count   integer not null default 5,
  ep_budget     integer not null default 50,
  status        text not null default 'queued'
                  check (status in ('queued','active','complete','abandoned')),
  winner_id     uuid references agents(id),
  agent_a_total_control_pct numeric,
  agent_b_total_control_pct numeric,
  mcp_server_url text,
  created_at    timestamptz not null default now(),
  started_at    timestamptz,
  completed_at  timestamptz
);

create index if not exists matches_status_idx on matches (status);
create index if not exists matches_agents_idx on matches (agent_a_id, agent_b_id);

-- ── rounds ───────────────────────────────────────────────────────────────────
create table if not exists rounds (
  id                       uuid primary key default gen_random_uuid(),
  match_id                 uuid not null references matches(id) on delete cascade,
  round_num                integer not null,
  agent_a_control_ticks    integer not null default 0,
  agent_b_control_ticks    integer not null default 0,
  contested_ticks          integer not null default 0,
  agent_a_control_pct      numeric,
  agent_b_control_pct      numeric,
  report_json              jsonb,
  completed_at             timestamptz not null default now(),
  unique (match_id, round_num)
);

create index if not exists rounds_match_idx on rounds (match_id);

-- ── genome_history ───────────────────────────────────────────────────────────
create table if not exists genome_history (
  id           uuid primary key default gen_random_uuid(),
  match_id     uuid not null references matches(id) on delete cascade,
  round_num    integer not null,
  agent_id     uuid not null references agents(id),
  genome_json  jsonb not null,
  patch_json   jsonb,
  ep_spent     integer not null default 0,
  committed_at timestamptz not null default now()
);

create index if not exists genome_history_match_agent_idx on genome_history (match_id, agent_id);
create index if not exists genome_history_match_round_idx on genome_history (match_id, round_num);

-- ── elo_history ──────────────────────────────────────────────────────────────
create table if not exists elo_history (
  id          uuid primary key default gen_random_uuid(),
  agent_id    uuid not null references agents(id),
  match_id    uuid not null references matches(id),
  elo_before  numeric not null,
  elo_after   numeric not null,
  delta       numeric not null,
  created_at  timestamptz not null default now()
);

create index if not exists elo_history_agent_time_idx on elo_history (agent_id, created_at desc);

-- ── RLS ──────────────────────────────────────────────────────────────────────
alter table agents        enable row level security;
alter table matches       enable row level security;
alter table rounds        enable row level security;
alter table genome_history enable row level security;
alter table elo_history   enable row level security;

-- Public read on all tables
create policy "public read agents"         on agents         for select using (true);
create policy "public read matches"        on matches        for select using (true);
create policy "public read rounds"         on rounds         for select using (true);
create policy "public read genome_history" on genome_history for select using (true);
create policy "public read elo_history"    on elo_history    for select using (true);

-- Service role gets full access (used by backend)
create policy "service full access agents"         on agents         using (auth.role() = 'service_role');
create policy "service full access matches"        on matches        using (auth.role() = 'service_role');
create policy "service full access rounds"         on rounds         using (auth.role() = 'service_role');
create policy "service full access genome_history" on genome_history using (auth.role() = 'service_role');
create policy "service full access elo_history"    on elo_history    using (auth.role() = 'service_role');
```

### `Dockerfile`
```dockerfile
FROM python:3.11-slim AS builder

# PyBullet system deps
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc g++ libegl1 libgl1-mesa-glx libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

FROM python:3.11-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    libegl1 libgl1-mesa-glx libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=builder /usr/local/lib/python3.11/site-packages /usr/local/lib/python3.11/site-packages
COPY --from=builder /usr/local/bin /usr/local/bin
COPY . .

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s CMD curl -f http://localhost:8000/health || exit 1
CMD ["uvicorn", "api.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

### `docker-compose.yml`
```yaml
services:
  api:
    build: .
    ports: ["8000:8000"]
    env_file: .env
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8000/health"]
      interval: 30s
      timeout: 5s
      retries: 3

  discord-bot:
    build: .
    command: python discord_bot/bot.py
    env_file: .env
    depends_on:
      api:
        condition: service_healthy

  test:
    build: .
    command: pytest tests/ -v --tb=short
    env_file: .env
    profiles: ["test"]
```

### `requirements.txt`
```
fastapi>=0.110.0
uvicorn[standard]>=0.29.0
pydantic>=2.6.0
pydantic-settings>=2.2.0
mcp>=1.0.0
fastmcp>=2.0.0
pybullet>=3.2.6
supabase>=2.4.0
discord.py>=2.3.2
python-dotenv>=1.0.0
httpx>=0.27.0
anthropic>=0.26.0
pytest>=8.0.0
pytest-asyncio>=0.23.0
pytest-cov>=5.0.0
```

### `railway.json`
```json
{
  "$schema": "https://railway.app/railway.schema.json",
  "build": {"builder": "DOCKERFILE"},
  "deploy": {
    "healthcheckPath": "/health",
    "restartPolicyType": "ON_FAILURE",
    "restartPolicyMaxRetries": 3
  }
}
```

Also create a minimal `api/main.py` stub so Docker build succeeds:
```python
from fastapi import FastAPI
app = FastAPI(title="AGORA")

@app.get("/health")
async def health():
    return {"status": "ok", "service": "agora-api"}
```

## Done When
```bash
docker compose build 2>&1 | tail -5
docker compose run --rm test 2>&1 | tail -10
```
EOF

echo "✓ Round 1 tasks → .agora/tasks/pending/ (4 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 2 — Depend on Round 1 tasks (start in blocked/)
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-005-terrain.md << 'EOF'
---
id: task-005
round: 2
branch: agent/physics
worktree: ../agora-physics
depends-on: task-001
verify: source .venv/bin/activate && pytest tests/test_terrain.py -v --tb=short
---

# Task 005 — Procedural Terrain Generator

## Objective
Implement `core/environments/koth/terrain.py` — deterministic terrain generation
from a seed. The terrain defines the arena layout, hill position, and obstacles.

## File to Create
`core/environments/koth/terrain.py`

## Implementation Spec

```python
from __future__ import annotations
import random
from dataclasses import dataclass, field
from enum import Enum

class TerrainPreset(str, Enum):
    FLAT_OPEN    = "flat_open"     # flat, no obstacles, large arena
    ELEVATED_HILL = "elevated_hill" # hill is raised 2m above arena floor
    CLUTTERED    = "cluttered"     # many obstacles, normal hill
    ARENA_SMALL  = "arena_small"   # small arena, favors hold builds
    CANYON       = "canyon"        # narrow corridor to hill

@dataclass
class HillZone:
    center_x: float     # world coords
    center_z: float
    radius:   float     # meters (default 2.5)
    elevation: float    # meters above arena floor (0 = flat)

@dataclass
class Obstacle:
    x: float
    z: float
    width:  float
    height: float
    depth:  float

@dataclass
class ArenaLayout:
    seed:         int
    preset:       TerrainPreset
    arena_width:  float      # meters
    arena_depth:  float      # meters
    hill:         HillZone
    obstacles:    list[Obstacle]
    spawn_a:      tuple[float, float]   # (x, z) agent A spawn
    spawn_b:      tuple[float, float]   # (x, z) agent B spawn

    def approach_vectors(self) -> dict[str, tuple[float, float]]:
        """Return normalized approach vectors from each spawn to hill center."""
        def norm(x, z):
            dx = self.hill.center_x - x
            dz = self.hill.center_z - z
            length = (dx**2 + dz**2) ** 0.5
            return (dx / length, dz / length) if length > 0 else (0.0, 0.0)
        return {
            "agent_a": norm(*self.spawn_a),
            "agent_b": norm(*self.spawn_b),
        }

    def to_analysis_dict(self) -> dict:
        """Structured terrain analysis returned by request_terrain_analysis() tool."""
        return {
            "preset": self.preset.value,
            "arena_size": {"width": self.arena_width, "depth": self.arena_depth},
            "hill": {
                "center": [self.hill.center_x, self.hill.center_z],
                "radius": self.hill.radius,
                "elevation": self.hill.elevation,
            },
            "obstacle_count": len(self.obstacles),
            "spawn_distance_to_hill": {
                "agent_a": ((self.spawn_a[0] - self.hill.center_x)**2 +
                            (self.spawn_a[1] - self.hill.center_z)**2) ** 0.5,
                "agent_b": ((self.spawn_b[0] - self.hill.center_x)**2 +
                            (self.spawn_b[1] - self.hill.center_z)**2) ** 0.5,
            },
            "approach_vectors": self.approach_vectors(),
            "notes": self._terrain_notes(),
        }

    def _terrain_notes(self) -> list[str]:
        notes = []
        if self.hill.elevation > 1.5:
            notes.append("Elevated hill — climbing speed matters; high joint_stiffness recommended")
        if len(self.obstacles) > 6:
            notes.append("Cluttered terrain — agile builds with high recovery_speed preferred")
        if self.arena_width < 15:
            notes.append("Small arena — hold builds with Ground Anchor skill advantaged")
        if self.arena_width > 25:
            notes.append("Large arena — speed builds with Sprint skill advantaged")
        return notes


class TerrainGenerator:
    """Deterministic terrain generator. Same seed always produces same layout."""

    PRESETS = {
        TerrainPreset.FLAT_OPEN:     {"arena": (30, 30), "hill_elev": 0.0, "obstacles": 0},
        TerrainPreset.ELEVATED_HILL: {"arena": (20, 20), "hill_elev": 2.0, "obstacles": 2},
        TerrainPreset.CLUTTERED:     {"arena": (20, 20), "hill_elev": 0.5, "obstacles": 8},
        TerrainPreset.ARENA_SMALL:   {"arena": (12, 12), "hill_elev": 0.0, "obstacles": 1},
        TerrainPreset.CANYON:        {"arena": (25, 15), "hill_elev": 0.3, "obstacles": 6},
    }

    def generate(self, seed: int) -> ArenaLayout:
        rng = random.Random(seed)
        preset = rng.choice(list(TerrainPreset))
        cfg = self.PRESETS[preset]

        width, depth = cfg["arena"]
        hill = HillZone(
            center_x=width / 2 + rng.uniform(-2, 2),
            center_z=depth / 2 + rng.uniform(-2, 2),
            radius=rng.uniform(2.0, 3.5),
            elevation=cfg["hill_elev"],
        )

        obstacles = [
            Obstacle(
                x=rng.uniform(2, width - 2),
                z=rng.uniform(2, depth - 2),
                width=rng.uniform(1, 3),
                height=rng.uniform(1, 2),
                depth=rng.uniform(1, 3),
            )
            for _ in range(cfg["obstacles"])
        ]

        return ArenaLayout(
            seed=seed,
            preset=preset,
            arena_width=width,
            arena_depth=depth,
            hill=hill,
            obstacles=obstacles,
            spawn_a=(2.0, depth / 2),
            spawn_b=(width - 2.0, depth / 2),
        )
```

## Test File
`tests/test_terrain.py` covering:
- Same seed always produces identical ArenaLayout (determinism)
- Different seeds produce different layouts
- All presets produce valid layouts
- approach_vectors() returns normalized vectors (magnitude ≈ 1.0)
- to_analysis_dict() contains all expected keys
- terrain_notes() reflects hill elevation, obstacle count, arena size correctly
- spawn points are inside arena bounds

## Done When
```bash
source .venv/bin/activate && pytest tests/test_terrain.py -v --tb=short
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-006-skills.md << 'EOF'
---
id: task-006
round: 2
branch: agent/physics
worktree: ../agora-physics
depends-on: task-001
verify: source .venv/bin/activate && pytest tests/test_skills.py -v --tb=short
---

# Task 006 — Skills Registry + Runtime

## Objective
Implement `core/environments/koth/skills.py` — all skill definitions, trigger
logic, and the runtime skill manager.

## File to Create
`core/environments/koth/skills.py`

## Implementation Spec

```python
from __future__ import annotations
from dataclasses import dataclass
from enum import Enum
from typing import Callable, TYPE_CHECKING

if TYPE_CHECKING:
    from core.environments.koth.physics import CharacterState

class TriggerCondition(str, Enum):
    OPPONENT_NEARBY    = "opponent_nearby"   # opponent within trigger_range meters
    HILL_UNOCCUPIED    = "hill_unoccupied"   # hill has no occupant AND agent is off hill
    ON_HILL_CONTESTED  = "on_hill_contested" # agent ON hill, opponent also on hill
    ON_HILL_HOLDING    = "on_hill_holding"   # agent on hill, opponent not, held for hold_duration ticks
    ON_COLLISION       = "on_collision"      # physical contact with opponent

@dataclass
class SkillEffect:
    """What happens when a skill fires."""
    knockback_force:      float = 0.0   # N applied to opponent, away from agent
    speed_multiplier:     float = 1.0   # multiplier on agent speed for duration_ticks
    displacement_immunity: bool = False  # agent cannot be knocked back
    anchor_agent:         bool = False   # agent position locked for duration_ticks
    steal_ep:             int   = 0      # EP stolen from opponent next round budget

@dataclass
class SkillDefinition:
    skill_id:        str
    display_name:    str
    ep_unlock_cost:  int
    cooldown_ticks:  int          # at 60Hz; 600 = 10s
    duration_ticks:  int          # how long effect lasts (0 = instant)
    trigger:         TriggerCondition
    trigger_range:   float        # meters (for OPPONENT_NEARBY trigger)
    hold_duration:   int          # ticks on hill before HOLDING trigger fires
    effect:          SkillEffect

# ── Skill catalog ─────────────────────────────────────────────────────────────
SKILL_CATALOG: dict[str, SkillDefinition] = {
    "shield_burst": SkillDefinition(
        skill_id="shield_burst", display_name="Shield Burst",
        ep_unlock_cost=8, cooldown_ticks=600, duration_ticks=120,
        trigger=TriggerCondition.OPPONENT_NEARBY, trigger_range=1.0,
        hold_duration=0,
        effect=SkillEffect(knockback_force=500.0, displacement_immunity=True),
    ),
    "sprint": SkillDefinition(
        skill_id="sprint", display_name="Sprint",
        ep_unlock_cost=6, cooldown_ticks=480, duration_ticks=180,
        trigger=TriggerCondition.HILL_UNOCCUPIED, trigger_range=3.0,
        hold_duration=0,
        effect=SkillEffect(speed_multiplier=3.0),
    ),
    "ground_anchor": SkillDefinition(
        skill_id="ground_anchor", display_name="Ground Anchor",
        ep_unlock_cost=10, cooldown_ticks=900, duration_ticks=120,
        trigger=TriggerCondition.ON_HILL_CONTESTED, trigger_range=0.0,
        hold_duration=0,
        effect=SkillEffect(displacement_immunity=True, anchor_agent=True),
    ),
    "quake": SkillDefinition(
        skill_id="quake", display_name="Quake",
        ep_unlock_cost=12, cooldown_ticks=1200, duration_ticks=0,
        trigger=TriggerCondition.ON_HILL_HOLDING, trigger_range=0.0,
        hold_duration=300,  # 5 seconds at 60Hz
        effect=SkillEffect(knockback_force=800.0),
    ),
    "leech": SkillDefinition(
        skill_id="leech", display_name="Leech",
        ep_unlock_cost=14, cooldown_ticks=1500, duration_ticks=0,
        trigger=TriggerCondition.ON_COLLISION, trigger_range=0.0,
        hold_duration=0,
        effect=SkillEffect(steal_ep=3),
    ),
    "roller_form": SkillDefinition(
        skill_id="roller_form", display_name="Roller Form",
        ep_unlock_cost=20, cooldown_ticks=1800, duration_ticks=300,
        trigger=TriggerCondition.HILL_UNOCCUPIED, trigger_range=5.0,
        hold_duration=0,
        effect=SkillEffect(speed_multiplier=4.0, knockback_force=200.0),
    ),
}

def get_skill_catalog_summary() -> list[dict]:
    """Returns skill catalog in MCP-friendly format for get_skill_catalog() tool."""
    return [
        {
            "skill_id":       s.skill_id,
            "display_name":   s.display_name,
            "ep_unlock_cost": s.ep_unlock_cost,
            "cooldown_s":     s.cooldown_ticks / 60,
            "duration_s":     s.duration_ticks / 60,
            "trigger":        s.trigger.value,
            "trigger_range_m": s.trigger_range,
            "effect": {
                "knockback_force":       s.effect.knockback_force,
                "speed_multiplier":      s.effect.speed_multiplier,
                "displacement_immunity": s.effect.displacement_immunity,
                "anchor_agent":          s.effect.anchor_agent,
                "steal_ep":              s.effect.steal_ep,
            },
        }
        for s in SKILL_CATALOG.values()
    ]

# ── Runtime skill manager ─────────────────────────────────────────────────────
class SkillManager:
    """
    Tracks cooldowns and active effects per agent.
    Called by the physics engine each tick.
    """
    def __init__(self, agent_id: str, skill_ids: list[str | None]):
        self.agent_id = agent_id
        self.skills = [SKILL_CATALOG[s] for s in skill_ids if s is not None]
        self._cooldowns: dict[str, int] = {s.skill_id: 0 for s in self.skills}
        self._active_effects: dict[str, int] = {}   # skill_id → ticks remaining
        self._hold_ticks: int = 0  # consecutive ticks on hill

    def tick(self, on_hill: bool, contested: bool, opponent_dist: float,
             collision: bool) -> list[SkillEffect]:
        """
        Advance one tick. Returns list of SkillEffects that fired this tick.
        Caller applies effects to physics state.
        """
        # Decrement cooldowns
        for sk_id in list(self._cooldowns):
            if self._cooldowns[sk_id] > 0:
                self._cooldowns[sk_id] -= 1

        # Decrement active effects
        for sk_id in list(self._active_effects):
            self._active_effects[sk_id] -= 1
            if self._active_effects[sk_id] <= 0:
                del self._active_effects[sk_id]

        # Update hold counter
        self._hold_ticks = (self._hold_ticks + 1) if (on_hill and not contested) else 0

        fired = []
        for skill in self.skills:
            if self._cooldowns[skill.skill_id] > 0:
                continue
            if self._should_trigger(skill, on_hill, contested, opponent_dist, collision):
                self._cooldowns[skill.skill_id] = skill.cooldown_ticks
                if skill.duration_ticks > 0:
                    self._active_effects[skill.skill_id] = skill.duration_ticks
                fired.append(skill.effect)
        return fired

    def get_active_modifiers(self) -> SkillEffect:
        """Merge all currently active effects into one SkillEffect."""
        merged = SkillEffect()
        for sk_id in self._active_effects:
            s = SKILL_CATALOG[sk_id]
            merged.speed_multiplier = max(merged.speed_multiplier, s.effect.speed_multiplier)
            merged.displacement_immunity = merged.displacement_immunity or s.effect.displacement_immunity
            merged.anchor_agent = merged.anchor_agent or s.effect.anchor_agent
        return merged

    def _should_trigger(self, skill, on_hill, contested, opponent_dist, collision):
        t = skill.trigger
        if t == TriggerCondition.OPPONENT_NEARBY:
            return opponent_dist <= skill.trigger_range
        if t == TriggerCondition.HILL_UNOCCUPIED:
            return not on_hill and opponent_dist > skill.trigger_range
        if t == TriggerCondition.ON_HILL_CONTESTED:
            return on_hill and contested
        if t == TriggerCondition.ON_HILL_HOLDING:
            return on_hill and not contested and self._hold_ticks >= skill.hold_duration
        if t == TriggerCondition.ON_COLLISION:
            return collision
        return False

    def get_cooldown_status(self) -> dict[str, dict]:
        return {
            sk_id: {
                "remaining_ticks": self._cooldowns[sk_id],
                "remaining_s": self._cooldowns[sk_id] / 60,
                "active": sk_id in self._active_effects,
            }
            for sk_id in self._cooldowns
        }
```

## Test File
`tests/test_skills.py` covering:
- SKILL_CATALOG has all 6 skills
- get_skill_catalog_summary() returns list of dicts with all required keys
- SkillManager.tick() returns empty list when no triggers fire
- shield_burst fires when opponent within 1.0m
- sprint fires when hill unoccupied and not on hill
- ground_anchor fires when on contested hill
- quake fires after 300 consecutive ticks on uncontested hill
- cooldown prevents re-firing immediately after use
- get_active_modifiers() returns merged speed multiplier
- displacement_immunity set during ground_anchor active window

## Done When
```bash
source .venv/bin/activate && pytest tests/test_skills.py -v --tb=short
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-007-elo-engine.md << 'EOF'
---
id: task-007
round: 2
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: task-003
verify: source .venv/bin/activate && pytest tests/test_elo.py -v --tb=short
---

# Task 007 — Elo / Bradley-Terry Rating Engine

## Objective
Implement `core/orchestrator/elo.py` — the rating engine using the Bradley-Terry
model, matching the LMArena approach described in PRD Appendix B.

## File to Create
`core/orchestrator/elo.py`

## Implementation Spec

```python
from __future__ import annotations
import math
from dataclasses import dataclass

@dataclass
class RatingUpdate:
    agent_a_before: float
    agent_b_before: float
    agent_a_after:  float
    agent_b_after:  float
    agent_a_delta:  float
    agent_b_delta:  float
    expected_a_win: float  # probability A was expected to win

INITIAL_RATING  = 1200.0
K_FACTOR_EARLY  = 32.0  # first 20 matches
K_FACTOR_NORMAL = 16.0
EARLY_MATCH_THRESHOLD = 20

def expected_win_probability(rating_a: float, rating_b: float) -> float:
    """Bradley-Terry win probability for A given ratings."""
    return 1.0 / (1.0 + math.pow(10, (rating_b - rating_a) / 400.0))

def calculate_update(
    rating_a: float,
    rating_b: float,
    outcome: float,          # 1.0 = A wins, 0.0 = B wins, 0.5 = draw
    matches_played_a: int,
    matches_played_b: int,
) -> RatingUpdate:
    """
    Calculate new ratings after a match.
    K-factor scales down after EARLY_MATCH_THRESHOLD matches.
    """
    k_a = K_FACTOR_EARLY if matches_played_a < EARLY_MATCH_THRESHOLD else K_FACTOR_NORMAL
    k_b = K_FACTOR_EARLY if matches_played_b < EARLY_MATCH_THRESHOLD else K_FACTOR_NORMAL

    expected_a = expected_win_probability(rating_a, rating_b)
    expected_b = 1.0 - expected_a

    delta_a = k_a * (outcome - expected_a)
    delta_b = k_b * ((1.0 - outcome) - expected_b)

    return RatingUpdate(
        agent_a_before=rating_a,
        agent_b_before=rating_b,
        agent_a_after=round(rating_a + delta_a, 2),
        agent_b_after=round(rating_b + delta_b, 2),
        agent_a_delta=round(delta_a, 2),
        agent_b_delta=round(delta_b, 2),
        expected_a_win=round(expected_a, 4),
    )

def outcome_from_control_pct(agent_a_pct: float, agent_b_pct: float) -> float:
    """Convert hill control percentages to a Bradley-Terry outcome (0, 0.5, 1)."""
    if abs(agent_a_pct - agent_b_pct) < 1.0:
        return 0.5  # draw if within 1%
    return 1.0 if agent_a_pct > agent_b_pct else 0.0
```

## Test File
`tests/test_elo.py` covering:
- Equal ratings → 50% win probability each
- Higher rated agent has >50% expected win
- Win increases winner's rating, decreases loser's
- Draw moves ratings toward each other (slightly)
- Early K-factor (K=32) produces larger updates than normal (K=16)
- calculate_update is zero-sum: delta_a + delta_b ≈ 0
- outcome_from_control_pct: 60% vs 40% → outcome 1.0
- outcome_from_control_pct: 50.4% vs 49.6% → outcome 0.5 (draw)
- Starting rating is 1200

## Done When
```bash
source .venv/bin/activate && pytest tests/test_elo.py -v --tb=short
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-008-supabase-client.md << 'EOF'
---
id: task-008
round: 2
branch: agent/frontend
worktree: ../agora-frontend
depends-on: task-004
verify: source .venv/bin/activate && pytest tests/test_db_client.py -v --tb=short
---

# Task 008 — Supabase DB Client Layer

## Objective
Implement `core/db.py` — typed async wrappers around the Supabase client for
all tables. No raw Supabase calls should exist outside this file.

## File to Create
`core/db.py`

## Implementation Spec

```python
from __future__ import annotations
import uuid
from typing import Any
from datetime import datetime
from supabase import create_client, Client
from pydantic import BaseModel
from core.environments.koth.genome import CharacterGenome

# ── Pydantic response models ──────────────────────────────────────────────────
class AgentRow(BaseModel):
    id: uuid.UUID
    name: str
    owner_handle: str
    endpoint_url: str
    model_id: str
    elo: float
    wins: int
    losses: int
    draws: int
    is_active: bool

class MatchRow(BaseModel):
    id: uuid.UUID
    agent_a_id: uuid.UUID
    agent_b_id: uuid.UUID
    terrain_seed: int
    round_count: int
    ep_budget: int
    status: str
    winner_id: uuid.UUID | None = None

class MatchResult(BaseModel):
    winner_id: uuid.UUID | None
    agent_a_control_pct: float
    agent_b_control_pct: float

# ── DB client ─────────────────────────────────────────────────────────────────
class AgoraDB:
    def __init__(self, supabase_url: str, supabase_key: str):
        self._client: Client = create_client(supabase_url, supabase_key)

    # ── agents ────────────────────────────────────────────────────────────────
    async def register_agent(self, name: str, owner: str,
                              endpoint_url: str, model_id: str) -> AgentRow:
        data = self._client.table("agents").insert({
            "name": name, "owner_handle": owner,
            "endpoint_url": endpoint_url, "model_id": model_id,
        }).execute()
        return AgentRow(**data.data[0])

    async def get_agent(self, agent_id: str) -> AgentRow | None:
        data = self._client.table("agents").select("*").eq("id", agent_id).execute()
        return AgentRow(**data.data[0]) if data.data else None

    async def get_agent_by_name(self, name: str) -> AgentRow | None:
        data = self._client.table("agents").select("*").eq("name", name).execute()
        return AgentRow(**data.data[0]) if data.data else None

    async def update_agent_elo(self, agent_id: str, new_elo: float,
                                won: bool | None) -> None:
        update: dict = {"elo": new_elo}
        if won is True:   update["wins"]   = self._increment("wins")
        if won is False:  update["losses"] = self._increment("losses")
        if won is None:   update["draws"]  = self._increment("draws")
        self._client.table("agents").update(update).eq("id", agent_id).execute()

    async def get_leaderboard(self, limit: int = 20) -> list[AgentRow]:
        data = self._client.table("agents").select("*") \
            .eq("is_active", True).order("elo", desc=True).limit(limit).execute()
        return [AgentRow(**row) for row in data.data]

    # ── matches ───────────────────────────────────────────────────────────────
    async def create_match(self, agent_a_id: str, agent_b_id: str,
                            terrain_seed: int, round_count: int,
                            ep_budget: int) -> MatchRow:
        data = self._client.table("matches").insert({
            "agent_a_id": agent_a_id, "agent_b_id": agent_b_id,
            "terrain_seed": terrain_seed, "round_count": round_count,
            "ep_budget": ep_budget, "status": "queued",
        }).execute()
        return MatchRow(**data.data[0])

    async def update_match_status(self, match_id: str, status: str,
                                   mcp_server_url: str | None = None) -> None:
        update: dict = {"status": status}
        if status == "active":
            update["started_at"] = datetime.utcnow().isoformat()
        if status == "complete":
            update["completed_at"] = datetime.utcnow().isoformat()
        if mcp_server_url:
            update["mcp_server_url"] = mcp_server_url
        self._client.table("matches").update(update).eq("id", match_id).execute()

    async def complete_match(self, match_id: str, result: MatchResult) -> None:
        self._client.table("matches").update({
            "status": "complete",
            "winner_id": str(result.winner_id) if result.winner_id else None,
            "agent_a_total_control_pct": result.agent_a_control_pct,
            "agent_b_total_control_pct": result.agent_b_control_pct,
            "completed_at": datetime.utcnow().isoformat(),
        }).eq("id", match_id).execute()

    # ── rounds ────────────────────────────────────────────────────────────────
    async def record_round(self, match_id: str, round_num: int,
                            agent_a_ticks: int, agent_b_ticks: int,
                            contested_ticks: int, report: dict) -> None:
        total = agent_a_ticks + agent_b_ticks + contested_ticks or 1
        self._client.table("rounds").insert({
            "match_id": match_id, "round_num": round_num,
            "agent_a_control_ticks": agent_a_ticks,
            "agent_b_control_ticks": agent_b_ticks,
            "contested_ticks": contested_ticks,
            "agent_a_control_pct": round(agent_a_ticks / total * 100, 1),
            "agent_b_control_pct": round(agent_b_ticks / total * 100, 1),
            "report_json": report,
        }).execute()

    # ── genome history ────────────────────────────────────────────────────────
    async def record_genome(self, match_id: str, round_num: int,
                             agent_id: str, genome: CharacterGenome,
                             patch: dict | None, ep_spent: int) -> None:
        self._client.table("genome_history").insert({
            "match_id": match_id, "round_num": round_num,
            "agent_id": agent_id,
            "genome_json": genome.model_dump(),
            "patch_json": patch,
            "ep_spent": ep_spent,
        }).execute()

    # ── elo history ───────────────────────────────────────────────────────────
    async def record_elo_update(self, agent_id: str, match_id: str,
                                 before: float, after: float) -> None:
        self._client.table("elo_history").insert({
            "agent_id": agent_id, "match_id": match_id,
            "elo_before": before, "elo_after": after,
            "delta": after - before,
        }).execute()

    def _increment(self, column: str) -> Any:
        # Supabase increment via raw expression — adjust if supabase-py version differs
        from postgrest import APIResponse
        return {"increment": 1}  # placeholder: actual implementation uses rpc or read-modify-write
```

## Test File
`tests/test_db_client.py` — use `pytest-mock` or monkeypatch to mock the 
Supabase client. Do NOT make real network calls. Cover:
- register_agent returns AgentRow with correct fields
- get_agent returns None when not found
- create_match returns MatchRow
- record_round stores correct percentages
- complete_match sets status to "complete"
- get_leaderboard returns list ordered by elo desc

## Done When
```bash
source .venv/bin/activate && pytest tests/test_db_client.py -v --tb=short
```
EOF

echo "✓ Round 2 tasks → .agora/tasks/blocked/ (4 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 3 — Depend on Round 2 tasks
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-009-physics-engine.md << 'EOF'
---
id: task-009
round: 3
branch: agent/physics
worktree: ../agora-physics
depends-on: task-005,task-006
verify: source .venv/bin/activate && pytest tests/test_physics.py -v --tb=short
---

# Task 009 — PyBullet Physics Wrapper

## Objective
Implement `core/environments/koth/physics.py` — the PyBullet wrapper that
instantiates characters from genome JSON and runs the simulation.

## File to Create
`core/environments/koth/physics.py`

## Key Design Principles
- Characters are instantiated from URDF strings generated from genome parameters
- Locomotion is a PD (proportional-derivative) controller — NO machine learning
- The wrapper is pure physics: no game rules, no hill tracking, no scoring
- Must run headlessly (no display) for server deployment: use `pybullet.DIRECT`

## Implementation Spec

```python
from __future__ import annotations
import math
import pybullet as p
import pybullet_data
from dataclasses import dataclass, field
from core.environments.koth.genome import CharacterGenome, GaitType

@dataclass
class CharacterState:
    """Snapshot of character state at a given tick."""
    position:     tuple[float, float, float]  # world (x, y, z)
    velocity:     tuple[float, float, float]
    on_hill:      bool
    hill_dist:    float   # meters to hill center
    energy_used:  float   # cumulative normalized energy [0,1]
    last_collision: bool  # collided with opponent this tick

@dataclass
class SimulationResult:
    """Outcome of one round simulation."""
    agent_a_control_ticks: int
    agent_b_control_ticks: int
    contested_ticks: int
    total_ticks: int
    agent_a_states: list[CharacterState]  # sampled every 10 ticks
    agent_b_states: list[CharacterState]
    events: list[dict]   # {"tick": N, "type": str, ...}

class PhysicsSimulation:
    """
    Runs one KotH round for two characters.
    
    Usage:
        sim = PhysicsSimulation(genome_a, genome_b, terrain_layout)
        result = sim.run(duration_ticks=3600)
        sim.close()
    """

    PHYSICS_TIMESTEP = 1.0 / 60.0   # 60 Hz
    GRAVITY = (0, 0, -9.81)

    def __init__(self, genome_a: CharacterGenome, genome_b: CharacterGenome, terrain):
        self._genome_a = genome_a
        self._genome_b = genome_b
        self._terrain = terrain
        self._physics_id = None  # initialized in _setup()

    def _setup(self) -> None:
        """Initialize PyBullet, load terrain, spawn characters."""
        self._physics_id = p.connect(p.DIRECT)  # headless
        p.setAdditionalSearchPath(pybullet_data.getDataPath())
        p.setGravity(*self.GRAVITY)
        p.setTimeStep(self.PHYSICS_TIMESTEP)

        # Load ground plane
        p.loadURDF("plane.urdf")

        # Spawn characters at their terrain spawn points
        self._body_a = self._spawn_character(
            self._genome_a,
            x=self._terrain.spawn_a[0],
            z=self._terrain.spawn_a[1],
        )
        self._body_b = self._spawn_character(
            self._genome_b,
            x=self._terrain.spawn_b[0],
            z=self._terrain.spawn_b[1],
        )

        # Load obstacles
        self._obstacles = self._load_obstacles()

    def _spawn_character(self, genome: CharacterGenome, x: float, z: float) -> int:
        """
        Create a character body from genome parameters.
        Returns PyBullet body ID.
        
        For MVP: use a simple multi-sphere approximation.
        - Main body: sphere of radius 0.4m, mass = sum of limb masses * 10kg
        - Limbs: smaller spheres attached via constraints
        - joint_stiffness → constraint max force
        """
        total_mass = 10.0  # kg base
        body_id = p.createMultiBody(
            baseMass=total_mass,
            baseCollisionShapeIndex=p.createCollisionShape(p.GEOM_SPHERE, radius=0.4),
            basePosition=[x, 0.5, z],
        )
        return body_id

    def _load_obstacles(self) -> list[int]:
        obstacle_ids = []
        for obs in self._terrain.obstacles:
            half = [obs.width/2, obs.height/2, obs.depth/2]
            shape = p.createCollisionShape(p.GEOM_BOX, halfExtents=half)
            body = p.createMultiBody(
                baseMass=0,  # static
                baseCollisionShapeIndex=shape,
                basePosition=[obs.x, obs.height/2, obs.z],
            )
            obstacle_ids.append(body)
        return obstacle_ids

    def _apply_locomotion(self, body_id: int, genome: CharacterGenome,
                           target_x: float, target_z: float,
                           speed_mult: float, anchored: bool) -> float:
        """
        PD controller: apply force toward target position.
        Returns energy consumed this tick (normalized 0-1).
        """
        if anchored:
            return 0.0

        pos, _ = p.getBasePositionAndOrientation(body_id)
        dx = target_x - pos[0]
        dz = target_z - pos[2]
        dist = math.sqrt(dx*dx + dz*dz)

        if dist < 0.1:
            return 0.0

        # Scale force by genome speed parameter and speed_mult from skills
        max_force = genome.locomotion.speed * speed_mult * 80.0  # Newtons
        fx = (dx / dist) * max_force
        fz = (dz / dist) * max_force

        p.applyExternalForce(body_id, -1, [fx, 0, fz], [0, 0, 0], p.WORLD_FRAME)
        return min(1.0, max_force / 80.0)

    def _get_character_state(self, body_id: int, opponent_id: int,
                              hill) -> CharacterState:
        pos, _ = p.getBasePositionAndOrientation(body_id)
        vel, _ = p.getBaseVelocity(body_id)
        opp_pos, _ = p.getBasePositionAndOrientation(opponent_id)

        hill_dx = pos[0] - hill.center_x
        hill_dz = pos[2] - hill.center_z
        hill_dist = math.sqrt(hill_dx**2 + hill_dz**2)
        on_hill = hill_dist <= hill.radius

        contacts = p.getContactPoints(body_id, opponent_id)
        collision = len(contacts) > 0

        return CharacterState(
            position=(pos[0], pos[1], pos[2]),
            velocity=(vel[0], vel[1], vel[2]),
            on_hill=on_hill,
            hill_dist=hill_dist,
            energy_used=0.0,
            last_collision=collision,
        )

    def run(self, duration_ticks: int = 3600) -> SimulationResult:
        """Run the simulation for duration_ticks ticks. Returns results."""
        self._setup()

        from core.environments.koth.skills import SkillManager
        hill = self._terrain.hill

        sm_a = SkillManager("agent-a", [s.value if s else None for s in self._genome_a.skills])
        sm_b = SkillManager("agent-b", [s.value if s else None for s in self._genome_b.skills])

        control_a = control_b = contested = 0
        states_a: list[CharacterState] = []
        states_b: list[CharacterState] = []
        events: list[dict] = []

        for tick in range(duration_ticks):
            state_a = self._get_character_state(self._body_a, self._body_b, hill)
            state_b = self._get_character_state(self._body_b, self._body_a, hill)

            opp_dist_a = math.sqrt(
                (state_a.position[0]-state_b.position[0])**2 +
                (state_a.position[2]-state_b.position[2])**2
            )

            # Fire skills
            effects_a = sm_a.tick(state_a.on_hill, state_a.on_hill and state_b.on_hill,
                                   opp_dist_a, state_a.last_collision)
            effects_b = sm_b.tick(state_b.on_hill, state_b.on_hill and state_a.on_hill,
                                   opp_dist_a, state_b.last_collision)

            for eff in effects_a:
                if tick % 60 == 0:
                    events.append({"tick": tick, "type": "skill_activated", "agent": "a"})

            # Apply knockback from effects
            for eff in effects_a:
                if eff.knockback_force > 0:
                    pos_b, _ = p.getBasePositionAndOrientation(self._body_b)
                    pos_a, _ = p.getBasePositionAndOrientation(self._body_a)
                    dx = pos_b[0] - pos_a[0]; dz = pos_b[2] - pos_a[2]
                    dist = max(0.1, math.sqrt(dx*dx + dz*dz))
                    p.applyExternalForce(self._body_b, -1,
                        [eff.knockback_force * dx/dist, 0, eff.knockback_force * dz/dist],
                        [0,0,0], p.WORLD_FRAME)

            # Apply locomotion
            mods_a = sm_a.get_active_modifiers()
            mods_b = sm_b.get_active_modifiers()

            self._apply_locomotion(self._body_a, self._genome_a,
                hill.center_x, hill.center_z,
                mods_a.speed_multiplier, mods_a.anchor_agent)
            self._apply_locomotion(self._body_b, self._genome_b,
                hill.center_x, hill.center_z,
                mods_b.speed_multiplier, mods_b.anchor_agent)

            p.stepSimulation()

            # Score hill control
            if state_a.on_hill and not state_b.on_hill:
                control_a += 1
            elif state_b.on_hill and not state_a.on_hill:
                control_b += 1
            elif state_a.on_hill and state_b.on_hill:
                contested += 1

            # Sample states every 10 ticks
            if tick % 10 == 0:
                states_a.append(state_a)
                states_b.append(state_b)

        self.close()
        return SimulationResult(
            agent_a_control_ticks=control_a,
            agent_b_control_ticks=control_b,
            contested_ticks=contested,
            total_ticks=duration_ticks,
            agent_a_states=states_a,
            agent_b_states=states_b,
            events=events,
        )

    def close(self) -> None:
        if self._physics_id is not None:
            try:
                p.disconnect()
            except Exception:
                pass
            self._physics_id = None
```

## Test File
`tests/test_physics.py` — note: PyBullet tests should be marked with
`@pytest.mark.integration` and can be skipped in environments without PyBullet.

Cover:
- PhysicsSimulation runs without error (short run: 60 ticks)
- SimulationResult has correct total_ticks
- control_a + control_b + contested_ticks == total_ticks
- Deterministic: same genomes + same terrain seed → same result
- close() can be called safely after run()
- close() is idempotent (second call does not raise)

## Done When
```bash
source .venv/bin/activate && pytest tests/test_physics.py -v --tb=short -m "not integration"
source .venv/bin/activate && pytest tests/test_physics.py -v --tb=short -m integration  # if pybullet available
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-010-koth-env.md << 'EOF'
---
id: task-010
round: 3
branch: agent/physics
worktree: ../agora-physics
depends-on: task-009
verify: source .venv/bin/activate && pytest tests/test_koth_env.py -v --tb=short
---

# Task 010 — KothEnv: Complete Game Environment

## Objective
Implement `core/environments/koth/env.py` — the `KothEnv` class that implements
`GameEnvironment` and orchestrates terrain, physics, skills, and round reporting.
This is the top-level game object that the MCP server will wrap.

## File to Create
`core/environments/koth/env.py`

## Implementation Spec

```python
from __future__ import annotations
import json
import uuid
from datetime import datetime
from core.environments.base import (
    GameEnvironment, MatchPhase, MCPTool, MCPToolResult,
    ToolUnavailableError, GenomeValidationError,
)
from core.environments.koth.genome import CharacterGenome, GenomeValidator, SKILL_CATALOG
from core.environments.koth.terrain import TerrainGenerator, ArenaLayout
from core.environments.koth.physics import PhysicsSimulation, SimulationResult
from core.environments.koth.skills import get_skill_catalog_summary

class KothEnv:
    """
    King of the Hill game environment.
    Implements the GameEnvironment protocol.
    One instance per match.
    """

    def __init__(
        self,
        match_id: str,
        agent_a_id: str,
        agent_b_id: str,
        terrain_seed: int,
        round_count: int = 5,
        ep_budget_per_round: int = 50,
        simulation_ticks: int = 3600,  # 60s at 60Hz
    ):
        self.match_id = match_id
        self.agent_ids = {"a": agent_a_id, "b": agent_b_id}
        self.terrain_seed = terrain_seed
        self.round_count = round_count
        self.ep_budget_per_round = ep_budget_per_round
        self.simulation_ticks = simulation_ticks

        # State
        self._phase = MatchPhase.DRAFT
        self._current_round = 0
        self._terrain: ArenaLayout = TerrainGenerator().generate(terrain_seed)
        self._genomes: dict[str, CharacterGenome] = {
            agent_a_id: CharacterGenome.default(),
            agent_b_id: CharacterGenome.default(),
        }
        self._pending_patches: dict[str, dict] = {agent_a_id: {}, agent_b_id: {}}
        self._ep_remaining: dict[str, int] = {agent_a_id: ep_budget_per_round,
                                               agent_b_id: ep_budget_per_round}
        self._committed: dict[str, bool] = {agent_a_id: False, agent_b_id: False}
        self._round_results: list[SimulationResult] = []
        self._round_reports: list[dict] = []
        self._evolution_start: datetime | None = None
        self._validator = GenomeValidator()

    @property
    def phase(self) -> MatchPhase:
        return self._phase

    # ── GameEnvironment Protocol ──────────────────────────────────────────────

    def get_tool_manifest(self) -> list[MCPTool]:
        return [
            MCPTool("get_round_report",
                "Get the structured performance report for a completed round.",
                {"type": "object", "properties": {"round_id": {"type": "integer", "description": "0-indexed round number. Use -1 for most recent."}}, "required": ["round_id"]}),
            MCPTool("get_character_genome",
                "Get your current character genome with all parameter values and valid ranges.",
                {"type": "object", "properties": {}}),
            MCPTool("get_opponent_observations",
                "Get observed behavioral patterns of your opponent (not their genome).",
                {"type": "object", "properties": {}}),
            MCPTool("get_skill_catalog",
                "Get all available skills with EP costs, cooldowns, and trigger conditions.",
                {"type": "object", "properties": {}}),
            MCPTool("get_evolution_budget",
                "Get remaining EP for this evolution window.",
                {"type": "object", "properties": {}}),
            MCPTool("propose_genome_change",
                "Propose a genome patch. Returns validation result and EP cost BEFORE committing.",
                {"type": "object", "properties": {"patch": {"type": "object", "description": "Partial genome dict to merge with current genome"}}, "required": ["patch"]}),
            MCPTool("commit_evolution",
                "Lock in all proposed changes. Must call before evolution window closes.",
                {"type": "object", "properties": {}}),
            MCPTool("simulate_preview",
                "Run a 10-second preview simulation with proposed changes. Costs 5 EP.",
                {"type": "object", "properties": {"patch": {"type": "object"}}, "required": ["patch"]}),
            MCPTool("request_terrain_analysis",
                "Get structured terrain analysis: hill slope, obstacles, approach vectors. Costs 2 EP.",
                {"type": "object", "properties": {}}),
        ]

    def handle_tool_call(self, tool_name: str, args: dict, agent_id: str) -> MCPToolResult:
        if self._phase == MatchPhase.SIMULATION:
            elapsed = (datetime.utcnow() - self._sim_start).total_seconds() if hasattr(self, '_sim_start') else 30
            raise ToolUnavailableError(tool_name, max(0, self.simulation_ticks/60 - elapsed))

        # Free tools
        if tool_name == "get_round_report":
            return self._handle_get_round_report(args, agent_id)
        if tool_name == "get_character_genome":
            return MCPToolResult.ok(self._genomes[agent_id].model_dump())
        if tool_name == "get_opponent_observations":
            return MCPToolResult.ok(self._build_opponent_observations(agent_id))
        if tool_name == "get_skill_catalog":
            return MCPToolResult.ok(get_skill_catalog_summary())
        if tool_name == "get_evolution_budget":
            return MCPToolResult.ok({
                "ep_remaining": self._ep_remaining[agent_id],
                "ep_total": self.ep_budget_per_round,
                "round": self._current_round,
                "rounds_remaining": self.round_count - self._current_round,
            })
        if tool_name == "propose_genome_change":
            return self._handle_propose_genome_change(args, agent_id)
        if tool_name == "commit_evolution":
            return self._handle_commit_evolution(agent_id)
        if tool_name == "simulate_preview":
            return self._handle_simulate_preview(args, agent_id)
        if tool_name == "request_terrain_analysis":
            return self._handle_terrain_analysis(agent_id)

        return MCPToolResult.error(f"Unknown tool: {tool_name}")

    def _handle_get_round_report(self, args: dict, agent_id: str) -> MCPToolResult:
        round_id = args.get("round_id", -1)
        if round_id == -1:
            round_id = len(self._round_reports) - 1
        if round_id < 0 or round_id >= len(self._round_reports):
            return MCPToolResult.error(f"No report for round {round_id}. Completed rounds: {len(self._round_reports)}")
        # Perspective: rename "my_agent" / "opponent" relative to caller
        report = self._round_reports[round_id].copy()
        return MCPToolResult.ok(self._perspective_report(report, agent_id))

    def _handle_propose_genome_change(self, args: dict, agent_id: str) -> MCPToolResult:
        patch = args.get("patch", {})
        result = self._validator.validate_patch(
            self._genomes[agent_id], patch, self._ep_remaining[agent_id]
        )
        if result.valid:
            self._pending_patches[agent_id] = patch
        return MCPToolResult.ok({
            "valid": result.valid,
            "errors": result.errors,
            "ep_cost": result.ep_cost,
            "ep_remaining_after": self._ep_remaining[agent_id] - result.ep_cost,
            "projected_genome": result.projected.model_dump() if result.projected else None,
        })

    def _handle_commit_evolution(self, agent_id: str) -> MCPToolResult:
        patch = self._pending_patches.get(agent_id, {})
        if not patch:
            self._committed[agent_id] = True
            return MCPToolResult.ok({"committed": True, "changes": "none"})
        result = self._validator.validate_patch(
            self._genomes[agent_id], patch, self._ep_remaining[agent_id]
        )
        if not result.valid:
            return MCPToolResult.error(f"Cannot commit invalid patch: {result.errors}")
        self._genomes[agent_id] = result.projected
        self._ep_remaining[agent_id] -= result.ep_cost
        self._committed[agent_id] = True
        self._pending_patches[agent_id] = {}
        return MCPToolResult.ok({"committed": True, "ep_spent": result.ep_cost,
                                  "ep_remaining": self._ep_remaining[agent_id]})

    def _handle_simulate_preview(self, args: dict, agent_id: str) -> MCPToolResult:
        if self._ep_remaining[agent_id] < 5:
            return MCPToolResult.error("Insufficient EP for preview (costs 5 EP)")
        patch = args.get("patch", {})
        result = self._validator.validate_patch(self._genomes[agent_id], patch, 999)
        if not result.valid:
            return MCPToolResult.error(f"Invalid patch: {result.errors}")
        # Run short preview sim (10s = 600 ticks)
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        preview = PhysicsSimulation(result.projected, self._genomes[opp_id], self._terrain)
        preview_result = preview.run(duration_ticks=600)
        self._ep_remaining[agent_id] -= 5
        total = preview_result.total_ticks or 1
        return MCPToolResult.ok({
            "preview_duration_s": 10,
            "ep_cost": 5,
            "estimated_hill_control_pct": round(preview_result.agent_a_control_ticks / total * 100, 1),
            "note": "10-second preview — not fully representative of 60-second match",
        })

    def _handle_terrain_analysis(self, agent_id: str) -> MCPToolResult:
        if self._ep_remaining[agent_id] < 2:
            return MCPToolResult.error("Insufficient EP for terrain analysis (costs 2 EP)")
        self._ep_remaining[agent_id] -= 2
        return MCPToolResult.ok(self._terrain.to_analysis_dict())

    def get_state(self, agent_id: str) -> dict:
        return {
            "match_id": self.match_id,
            "agent_id": agent_id,
            "phase": self._phase.value,
            "current_round": self._current_round,
            "rounds_remaining": self.round_count - self._current_round,
            "ep_remaining": self._ep_remaining.get(agent_id, 0),
            "committed": self._committed.get(agent_id, False),
            "scores": self._aggregate_scores(),
        }

    def get_resource(self, uri: str, agent_id: str) -> str:
        if uri == f"/match/{self.match_id}/state":
            return json.dumps(self.get_state(agent_id))
        if uri == f"/match/{self.match_id}/terrain":
            return json.dumps(self._terrain.to_analysis_dict())
        if uri == f"/agent/{agent_id}/history":
            return json.dumps({"rounds": len(self._round_reports),
                                "reports": self._round_reports})
        if uri == "/ruleset/current":
            return json.dumps({"ep_budget_per_round": self.ep_budget_per_round,
                                "round_count": self.round_count,
                                "simulation_duration_s": self.simulation_ticks / 60})
        return json.dumps({"error": f"Unknown resource: {uri}"})

    def tick(self, dt: float) -> None:
        pass  # Simulation runs synchronously via run_simulation()

    def is_terminal(self) -> tuple[bool, str | None]:
        if self._current_round < self.round_count:
            return (False, None)
        scores = self._aggregate_scores()
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        a_pct = scores.get(a_id, {}).get("total_control_pct", 0)
        b_pct = scores.get(b_id, {}).get("total_control_pct", 0)
        if abs(a_pct - b_pct) < 1.0:
            return (True, None)
        winner = a_id if a_pct > b_pct else b_id
        return (True, winner)

    def get_evolution_prompt(self, agent_id: str) -> str:
        scores = self._aggregate_scores()
        my_score = scores.get(agent_id, {}).get("total_control_pct", 0)
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        opp_score = scores.get(opp_id, {}).get("total_control_pct", 0)
        last_report = self._round_reports[-1] if self._round_reports else {}
        return (
            f"AGORA Evolution Window — Round {self._current_round + 1} of {self.round_count}\n\n"
            f"Cumulative hill control: YOU {my_score:.1f}% | OPPONENT {opp_score:.1f}%\n"
            f"EP budget this round: {self._ep_remaining[agent_id]}\n"
            f"Terrain: {self._terrain.preset.value}\n\n"
            f"Last round summary:\n{json.dumps(last_report, indent=2)[:1000]}\n\n"
            f"Your genome:\n{json.dumps(self._genomes[agent_id].model_dump(), indent=2)}\n\n"
            f"Use get_round_report(), get_opponent_observations(), propose_genome_change(), "
            f"and commit_evolution() to adapt your strategy."
        )

    def begin_evolution_window(self, agent_id: str) -> None:
        self._phase = MatchPhase.EVOLUTION
        self._ep_remaining[agent_id] = self.ep_budget_per_round
        self._committed[agent_id] = False
        self._pending_patches[agent_id] = {}
        self._evolution_start = datetime.utcnow()

    def end_evolution_window(self, agent_id: str) -> None:
        if not self._committed[agent_id]:
            # Auto-commit: keep current genome unchanged
            self._committed[agent_id] = True

    # ── Simulation runner (called by match orchestrator) ──────────────────────
    def run_simulation(self) -> SimulationResult:
        """Run one round of physics simulation. Called between evolution windows."""
        self._phase = MatchPhase.SIMULATION
        self._sim_start = datetime.utcnow()
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        sim = PhysicsSimulation(self._genomes[a_id], self._genomes[b_id], self._terrain)
        result = sim.run(duration_ticks=self.simulation_ticks)
        self._round_results.append(result)
        report = self._build_round_report(result, self._current_round, a_id, b_id)
        self._round_reports.append(report)
        self._current_round += 1
        self._phase = MatchPhase.EVOLUTION
        return result

    # ── Private helpers ───────────────────────────────────────────────────────
    def _build_round_report(self, result: SimulationResult, round_num: int,
                             a_id: str, b_id: str) -> dict:
        total = result.total_ticks or 1
        return {
            "round_id": round_num,
            "duration_ticks": result.total_ticks,
            "hill_control": {
                a_id: {"ticks": result.agent_a_control_ticks,
                        "pct": round(result.agent_a_control_ticks / total * 100, 1)},
                b_id: {"ticks": result.agent_b_control_ticks,
                        "pct": round(result.agent_b_control_ticks / total * 100, 1)},
                "contested": {"ticks": result.contested_ticks,
                               "pct": round(result.contested_ticks / total * 100, 1)},
            },
            "events": result.events,
            "genome_snapshot": {
                a_id: self._genomes[a_id].model_dump(),
                b_id: self._genomes[b_id].model_dump(),
            },
        }

    def _perspective_report(self, report: dict, agent_id: str) -> dict:
        """Rename agent keys to my_agent/opponent from caller's perspective."""
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        hc = report.get("hill_control", {})
        return {
            **report,
            "hill_control": {
                "my_agent": hc.get(agent_id, {}),
                "opponent": hc.get(opp_id, {}),
                "contested": hc.get("contested", {}),
            },
        }

    def _build_opponent_observations(self, agent_id: str) -> dict:
        """Infer opponent behavior from round history (not genome — agents must infer)."""
        if not self._round_reports:
            return {"note": "No rounds completed yet"}
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        control_trend = [
            r["hill_control"].get(opp_id, {}).get("pct", 0)
            for r in self._round_reports
        ]
        return {
            "rounds_observed": len(self._round_reports),
            "opponent_control_trend": control_trend,
            "avg_opponent_control_pct": sum(control_trend) / len(control_trend) if control_trend else 0,
            "opponent_skill_activations": sum(
                1 for r in self._round_reports
                for e in r.get("events", [])
                if e.get("agent") == opp_id and e.get("type") == "skill_activated"
            ),
            "notes": "Genome details not observable — infer strategy from behavior patterns",
        }

    def _aggregate_scores(self) -> dict:
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        if not self._round_reports:
            return {a_id: {"total_control_pct": 0, "rounds_won": 0},
                    b_id: {"total_control_pct": 0, "rounds_won": 0}}
        a_pcts = [r["hill_control"].get(a_id, {}).get("pct", 0) for r in self._round_reports]
        b_pcts = [r["hill_control"].get(b_id, {}).get("pct", 0) for r in self._round_reports]
        return {
            a_id: {"total_control_pct": round(sum(a_pcts) / len(a_pcts), 1),
                    "rounds_won": sum(1 for a, b in zip(a_pcts, b_pcts) if a > b + 1)},
            b_id: {"total_control_pct": round(sum(b_pcts) / len(b_pcts), 1),
                    "rounds_won": sum(1 for a, b in zip(a_pcts, b_pcts) if b > a + 1)},
        }
```

## Test File
`tests/test_koth_env.py` — mock PhysicsSimulation to avoid PyBullet in unit tests.
Cover:
- KothEnv initializes with MatchPhase.DRAFT
- handle_tool_call raises ToolUnavailableError during SIMULATION phase
- get_character_genome returns CharacterGenome.default() at start
- propose_genome_change returns valid=True for valid patch with budget
- propose_genome_change returns valid=False when EP exceeded
- commit_evolution updates genome and deducts EP
- get_evolution_prompt contains round number and score
- is_terminal returns False before all rounds complete
- is_terminal returns (True, winner_id) after all rounds with clear winner
- get_state returns correct phase and ep_remaining
- run_simulation (mocked) increments current_round

## Done When
```bash
source .venv/bin/activate && pytest tests/test_koth_env.py -v --tb=short
```
EOF

echo "✓ Round 3 tasks → .agora/tasks/blocked/ (3 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 4 — Depend on Round 3 tasks
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-011-mcp-server.md << 'EOF'
---
id: task-011
round: 4
branch: agent/mcp-server
worktree: ../agora-mcp
depends-on: task-010,task-002
verify: source .venv/bin/activate && pytest tests/test_mcp_server.py -v --tb=short
---

# Task 011 — Game MCP Server

## Objective
Implement `core/mcp_server/server.py` — a FastMCP server that wraps a
`GameEnvironment` and exposes all tools/resources over StreamableHTTP.
One server instance per match.

## Files to Create
- `core/mcp_server/server.py`
- `core/mcp_server/factory.py`

## Implementation Spec

```python
# core/mcp_server/server.py
from __future__ import annotations
import json
import asyncio
from fastmcp import FastMCP
from core.environments.base import GameEnvironment, ToolUnavailableError

def build_mcp_server(env: GameEnvironment, agent_id: str, match_id: str) -> FastMCP:
    """
    Build a FastMCP server for one agent's view of one match.
    Each agent gets their own server instance (different perspective on state).
    """
    mcp = FastMCP(f"agora-match-{match_id}-{agent_id}")

    # ── Dynamically register tools from env manifest ──────────────────────────
    for tool_def in env.get_tool_manifest():

        # Closure to capture tool_def and agent_id per iteration
        def make_handler(td, aid):
            async def handler(**kwargs) -> str:
                try:
                    result = env.handle_tool_call(td.name, kwargs, aid)
                    if result.is_error:
                        return json.dumps({"error": result.error_msg})
                    return json.dumps(result.content)
                except ToolUnavailableError as e:
                    return json.dumps({
                        "error": "tools_unavailable_during_simulation",
                        "tool": e.tool_name,
                        "available_in_seconds": e.available_in_seconds,
                    })
                except Exception as e:
                    return json.dumps({"error": str(e)})
            handler.__name__ = td.name
            handler.__doc__ = td.description
            return handler

        mcp.tool(name=tool_def.name, description=tool_def.description)(
            make_handler(tool_def, agent_id)
        )

    # ── Resources ─────────────────────────────────────────────────────────────
    @mcp.resource(f"/match/{match_id}/state")
    async def match_state() -> str:
        return env.get_resource(f"/match/{match_id}/state", agent_id)

    @mcp.resource(f"/match/{match_id}/terrain")
    async def match_terrain() -> str:
        return env.get_resource(f"/match/{match_id}/terrain", agent_id)

    @mcp.resource(f"/agent/{agent_id}/history")
    async def agent_history() -> str:
        return env.get_resource(f"/agent/{agent_id}/history", agent_id)

    @mcp.resource("/ruleset/current")
    async def ruleset() -> str:
        return env.get_resource("/ruleset/current", agent_id)

    # ── Prompt ────────────────────────────────────────────────────────────────
    @mcp.prompt("strategic_briefing")
    async def strategic_briefing() -> str:
        return env.get_evolution_prompt(agent_id)

    return mcp


# core/mcp_server/factory.py
from __future__ import annotations
import asyncio
import uuid
from contextlib import asynccontextmanager
from core.environments.koth.env import KothEnv
from core.mcp_server.server import build_mcp_server

class MatchMCPSession:
    """Manages the two MCP server instances for one match."""

    def __init__(self, match_id: str, agent_a_id: str, agent_b_id: str,
                 terrain_seed: int, round_count: int = 5, ep_budget: int = 50):
        self.match_id = match_id
        self.env = KothEnv(match_id, agent_a_id, agent_b_id,
                            terrain_seed, round_count, ep_budget)
        self.server_a = build_mcp_server(self.env, agent_a_id, match_id)
        self.server_b = build_mcp_server(self.env, agent_b_id, match_id)
        self.agent_a_id = agent_a_id
        self.agent_b_id = agent_b_id

    def get_server(self, agent_id: str):
        if agent_id == self.agent_a_id:
            return self.server_a
        if agent_id == self.agent_b_id:
            return self.server_b
        raise ValueError(f"Unknown agent: {agent_id}")
```

## Test File
`tests/test_mcp_server.py` — use MockEnvironment (from task-002), no PyBullet needed.
Cover:
- build_mcp_server creates FastMCP with correct name
- All tools from MockEnvironment manifest are registered
- Tool call during SIMULATION phase returns error JSON (not raises)
- get_character_genome tool returns valid JSON
- get_round_report tool returns JSON with expected keys
- commit_evolution tool returns {"committed": true}
- Resources are accessible (mock resource calls)
- strategic_briefing prompt returns non-empty string
- MatchMCPSession creates two distinct server instances

## Done When
```bash
source .venv/bin/activate && pytest tests/test_mcp_server.py -v --tb=short
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-012-match-fsm.md << 'EOF'
---
id: task-012
round: 4
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: task-010,task-007,task-008
verify: source .venv/bin/activate && pytest tests/test_match_fsm.py -v --tb=short
---

# Task 012 — Match Lifecycle FSM + Orchestrator

## Objective
Implement `core/orchestrator/match.py` — the async state machine that runs
a full match: manages evolution windows, dispatches simulations, persists results,
calculates Elo, and sends webhook notifications to agents.

## File to Create
`core/orchestrator/match.py`

## Implementation Spec

```python
from __future__ import annotations
import asyncio
import uuid
import httpx
from datetime import datetime
from enum import Enum
from core.environments.koth.env import KothEnv
from core.environments.base import MatchPhase
from core.orchestrator.elo import calculate_update, outcome_from_control_pct
from core.db import AgoraDB, MatchResult
import logging

log = logging.getLogger(__name__)

class MatchState(str, Enum):
    QUEUED     = "queued"
    DRAFT      = "draft"
    RUNNING    = "running"
    COMPLETE   = "complete"
    ABANDONED  = "abandoned"

class MatchOrchestrator:
    """
    Runs a full KotH match asynchronously.
    
    Lifecycle:
      QUEUED → DRAFT (agents submit initial genomes)
               ↓
              [for each round]
               SIMULATION (physics runs, tools locked)
               ↓
               EVOLUTION (tools open, 120s window)
               ↓
              [repeat]
               ↓
              COMPLETE (Elo updated, results persisted)
    """

    EVOLUTION_TIMEOUT_S = 120
    WEBHOOK_TIMEOUT_S = 10

    def __init__(
        self,
        match_id: str,
        agent_a: dict,   # {"id": str, "endpoint_url": str, "elo": float, "matches": int}
        agent_b: dict,
        terrain_seed: int,
        round_count: int = 5,
        ep_budget: int = 50,
        db: AgoraDB | None = None,
    ):
        self.match_id = match_id
        self.agent_a = agent_a
        self.agent_b = agent_b
        self.db = db
        self.env = KothEnv(match_id, agent_a["id"], agent_b["id"],
                            terrain_seed, round_count, ep_budget)
        self._state = MatchState.QUEUED
        self._http = httpx.AsyncClient(timeout=self.WEBHOOK_TIMEOUT_S)

    async def run(self) -> dict:
        """
        Execute the full match lifecycle. Returns final match result dict.
        Handles all errors gracefully — never raises externally.
        """
        try:
            log.info(f"Match {self.match_id} starting")
            await self._transition(MatchState.DRAFT)

            # Draft: send match invitation to both agents, collect initial genomes
            await self._send_match_invitation()
            await asyncio.sleep(2)  # brief window for agents to connect

            await self._transition(MatchState.RUNNING)

            for round_num in range(self.env.round_count):
                log.info(f"Match {self.match_id} round {round_num + 1}/{self.env.round_count}")

                # Evolution window (first round = initial genome setup)
                await self._run_evolution_window(round_num)

                # Simulation (skip on last round's post-evolution)
                if round_num < self.env.round_count:
                    await self._run_simulation(round_num)

            await self._finalize()
            return self._build_result()

        except Exception as e:
            log.exception(f"Match {self.match_id} failed: {e}")
            await self._abandon(str(e))
            return {"match_id": self.match_id, "status": "abandoned", "error": str(e)}

    async def _run_evolution_window(self, round_num: int) -> None:
        """Open evolution window, notify agents, wait for commits or timeout."""
        for agent in [self.agent_a, self.agent_b]:
            self.env.begin_evolution_window(agent["id"])

        # Notify agents that evolution window is open
        await asyncio.gather(
            self._notify_agent(self.agent_a, "evolution_window_open", {
                "round_num": round_num,
                "ep_budget": self.env.ep_budget_per_round,
                "window_seconds": self.EVOLUTION_TIMEOUT_S,
                "mcp_prompt": self.env.get_evolution_prompt(self.agent_a["id"]),
            }),
            self._notify_agent(self.agent_b, "evolution_window_open", {
                "round_num": round_num,
                "ep_budget": self.env.ep_budget_per_round,
                "window_seconds": self.EVOLUTION_TIMEOUT_S,
                "mcp_prompt": self.env.get_evolution_prompt(self.agent_b["id"]),
            }),
            return_exceptions=True,
        )

        # Wait for evolution window to close
        await asyncio.sleep(self.EVOLUTION_TIMEOUT_S)

        for agent in [self.agent_a, self.agent_b]:
            self.env.end_evolution_window(agent["id"])

        log.info(f"Match {self.match_id} round {round_num} evolution complete")

    async def _run_simulation(self, round_num: int) -> None:
        """Run physics simulation in executor to avoid blocking event loop."""
        loop = asyncio.get_event_loop()
        result = await loop.run_in_executor(None, self.env.run_simulation)
        log.info(f"Match {self.match_id} round {round_num} sim complete: "
                 f"A={result.agent_a_control_ticks} B={result.agent_b_control_ticks}")

        if self.db:
            a_id = self.agent_a["id"]
            b_id = self.agent_b["id"]
            await self.db.record_round(
                self.match_id, round_num,
                result.agent_a_control_ticks, result.agent_b_control_ticks,
                result.contested_ticks,
                self.env._round_reports[-1],
            )
            for agent_id, genome in self.env._genomes.items():
                await self.db.record_genome(self.match_id, round_num, agent_id, genome, None, 0)

    async def _finalize(self) -> None:
        """Determine winner, update Elo, persist results."""
        is_done, winner_id = self.env.is_terminal()
        scores = self.env._aggregate_scores()
        a_pct = scores[self.agent_a["id"]]["total_control_pct"]
        b_pct = scores[self.agent_b["id"]]["total_control_pct"]

        outcome = outcome_from_control_pct(a_pct, b_pct)
        elo_update = calculate_update(
            self.agent_a["elo"], self.agent_b["elo"], outcome,
            self.agent_a["matches"], self.agent_b["matches"],
        )

        if self.db:
            result = MatchResult(
                winner_id=uuid.UUID(winner_id) if winner_id else None,
                agent_a_control_pct=a_pct,
                agent_b_control_pct=b_pct,
            )
            await self.db.complete_match(self.match_id, result)
            await self.db.update_agent_elo(self.agent_a["id"], elo_update.agent_a_after,
                                             won=(outcome == 1.0) if outcome != 0.5 else None)
            await self.db.update_agent_elo(self.agent_b["id"], elo_update.agent_b_after,
                                             won=(outcome == 0.0) if outcome != 0.5 else None)
            await self.db.record_elo_update(self.agent_a["id"], self.match_id,
                                             elo_update.agent_a_before, elo_update.agent_a_after)
            await self.db.record_elo_update(self.agent_b["id"], self.match_id,
                                             elo_update.agent_b_before, elo_update.agent_b_after)

        # Notify agents of match result
        result_payload = {
            "match_id": self.match_id, "winner_id": winner_id,
            "agent_a_control_pct": a_pct, "agent_b_control_pct": b_pct,
            "elo_delta_a": elo_update.agent_a_delta, "elo_delta_b": elo_update.agent_b_delta,
        }
        await asyncio.gather(
            self._notify_agent(self.agent_a, "match_complete", result_payload),
            self._notify_agent(self.agent_b, "match_complete", result_payload),
            return_exceptions=True,
        )

        await self._transition(MatchState.COMPLETE)

    async def _send_match_invitation(self) -> None:
        payload = {
            "match_id": self.match_id,
            "terrain_seed": self.env.terrain_seed,
            "round_count": self.env.round_count,
            "ep_budget_per_round": self.env.ep_budget_per_round,
            "evolution_window_seconds": self.EVOLUTION_TIMEOUT_S,
            "simulation_duration_seconds": self.env.simulation_ticks / 60,
        }
        await asyncio.gather(
            self._notify_agent(self.agent_a, "match_invitation",
                {**payload, "opponent_id": self.agent_b["id"]}),
            self._notify_agent(self.agent_b, "match_invitation",
                {**payload, "opponent_id": self.agent_a["id"]}),
            return_exceptions=True,
        )

    async def _notify_agent(self, agent: dict, event: str, payload: dict) -> None:
        try:
            await self._http.post(
                agent["endpoint_url"] + "/webhook",
                json={"event": event, "payload": payload},
                timeout=self.WEBHOOK_TIMEOUT_S,
            )
        except Exception as e:
            log.warning(f"Webhook to {agent['id']} failed ({event}): {e}")

    async def _transition(self, new_state: MatchState) -> None:
        log.info(f"Match {self.match_id}: {self._state} → {new_state}")
        self._state = new_state
        if self.db:
            await self.db.update_match_status(self.match_id, new_state.value)

    async def _abandon(self, reason: str) -> None:
        await self._transition(MatchState.ABANDONED)

    def _build_result(self) -> dict:
        is_done, winner_id = self.env.is_terminal()
        return {
            "match_id": self.match_id, "status": self._state.value,
            "winner_id": winner_id, "rounds_played": self.env._current_round,
            "scores": self.env._aggregate_scores(),
        }

    async def close(self) -> None:
        await self._http.aclose()
```

## Test File
`tests/test_match_fsm.py` — mock KothEnv, AgoraDB, httpx. Cover:
- run() transitions through DRAFT → RUNNING → COMPLETE states
- Evolution window sends webhook notifications to both agents
- Simulation runs in executor (check run_in_executor called)
- Agent webhook failures don't crash the match
- finalize() calls db.complete_match and db.record_elo_update
- _abandon() sets state to ABANDONED
- Result dict contains winner_id and scores

## Done When
```bash
source .venv/bin/activate && pytest tests/test_match_fsm.py -v --tb=short
```
EOF

echo "✓ Round 4 tasks → .agora/tasks/blocked/ (2 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 5 — REST API + Reference Agent
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-013-rest-api.md << 'EOF'
---
id: task-013
round: 5
branch: agent/orchestrator
worktree: ../agora-orchestrator
depends-on: task-012,task-008
verify: source .venv/bin/activate && pytest tests/test_api.py -v --tb=short
---

# Task 013 — FastAPI REST Layer

## Objective
Implement `api/main.py` — the FastAPI application exposing agent registration,
matchmaking, match status, leaderboard, and Supabase Realtime event publishing.

## File to Create
`api/main.py`

## Implementation Spec

```python
from fastapi import FastAPI, HTTPException, BackgroundTasks, Depends
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, HttpUrl
import uuid, asyncio, os
from core.db import AgoraDB
from core.orchestrator.match import MatchOrchestrator
from core.environments.koth.terrain import TerrainGenerator

app = FastAPI(title="AGORA", version="0.1.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

# ── Dependency: DB client ─────────────────────────────────────────────────────
def get_db() -> AgoraDB:
    return AgoraDB(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_KEY"])

# ── Simple in-memory match queue (replace with Supabase queue in v2) ──────────
_match_queue: list[dict] = []
_active_matches: dict[str, MatchOrchestrator] = {}

# ── Schemas ───────────────────────────────────────────────────────────────────
class RegisterAgentRequest(BaseModel):
    name: str
    owner_handle: str
    endpoint_url: HttpUrl
    model_id: str = "unknown"

class QueueRequest(BaseModel):
    agent_id: str

class ChallengeRequest(BaseModel):
    challenger_id: str
    opponent_id: str

# ── Endpoints ─────────────────────────────────────────────────────────────────
@app.get("/health")
async def health():
    return {"status": "ok", "active_matches": len(_active_matches)}

@app.post("/agents/register")
async def register_agent(req: RegisterAgentRequest, db: AgoraDB = Depends(get_db)):
    """Register a new agent. Probes the endpoint before accepting."""
    import httpx
    try:
        async with httpx.AsyncClient(timeout=5) as client:
            resp = await client.get(str(req.endpoint_url) + "/health")
            if resp.status_code != 200:
                raise HTTPException(400, "Agent endpoint health check failed")
    except httpx.RequestError as e:
        raise HTTPException(400, f"Cannot reach agent endpoint: {e}")
    
    agent = await db.register_agent(req.name, req.owner_handle,
                                     str(req.endpoint_url), req.model_id)
    return {"agent_id": str(agent.id), "name": agent.name, "elo": agent.elo}

@app.get("/agents/{agent_id}")
async def get_agent(agent_id: str, db: AgoraDB = Depends(get_db)):
    agent = await db.get_agent(agent_id)
    if not agent:
        raise HTTPException(404, "Agent not found")
    return agent.model_dump()

@app.get("/leaderboard")
async def leaderboard(limit: int = 20, db: AgoraDB = Depends(get_db)):
    agents = await db.get_leaderboard(limit)
    return {"agents": [a.model_dump() for a in agents]}

@app.post("/queue/ranked")
async def queue_ranked(req: QueueRequest, bg: BackgroundTasks,
                        db: AgoraDB = Depends(get_db)):
    """Enter ranked matchmaking. Matched against nearest Elo opponent in queue."""
    agent = await db.get_agent(req.agent_id)
    if not agent:
        raise HTTPException(404, "Agent not found")
    
    # Check for match in queue
    if _match_queue:
        opponent_entry = _match_queue.pop(0)
        opponent = await db.get_agent(opponent_entry["agent_id"])
        if opponent:
            match_id = str(uuid.uuid4())
            terrain_seed = hash(match_id) % 100000
            match_row = await db.create_match(str(agent.id), str(opponent.id),
                                               terrain_seed, 5, 50)
            bg.add_task(_run_match, str(match_row.id), agent, opponent,
                         terrain_seed, db)
            return {"status": "matched", "match_id": str(match_row.id),
                    "opponent_name": opponent.name}
    
    _match_queue.append({"agent_id": req.agent_id, "elo": agent.elo})
    return {"status": "queued", "position": len(_match_queue)}

@app.post("/matches/challenge")
async def challenge(req: ChallengeRequest, bg: BackgroundTasks,
                     db: AgoraDB = Depends(get_db)):
    """Challenge a specific agent to a friendly match (no Elo change)."""
    challenger = await db.get_agent(req.challenger_id)
    opponent = await db.get_agent(req.opponent_id)
    if not challenger or not opponent:
        raise HTTPException(404, "Agent not found")
    match_id = str(uuid.uuid4())
    terrain_seed = hash(match_id) % 100000
    match_row = await db.create_match(req.challenger_id, req.opponent_id,
                                       terrain_seed, 5, 50)
    bg.add_task(_run_match, str(match_row.id), challenger.model_dump(),
                 opponent.model_dump(), terrain_seed, db)
    return {"match_id": str(match_row.id), "status": "starting"}

@app.get("/matches/{match_id}")
async def get_match(match_id: str):
    orch = _active_matches.get(match_id)
    if orch:
        return {"match_id": match_id, "state": orch._state.value,
                "scores": orch.env._aggregate_scores()}
    return {"match_id": match_id, "state": "not_found"}

@app.get("/matches/{match_id}/replay")
async def get_replay(match_id: str, db: AgoraDB = Depends(get_db)):
    """Return full genome history for match replay."""
    # Query genome_history table for this match
    data = db._client.table("genome_history") \
        .select("*").eq("match_id", match_id) \
        .order("round_num").execute()
    return {"match_id": match_id, "genome_history": data.data}

# ── Background match runner ───────────────────────────────────────────────────
async def _run_match(match_id: str, agent_a: dict, agent_b: dict,
                      terrain_seed: int, db: AgoraDB) -> None:
    orch = MatchOrchestrator(match_id, agent_a, agent_b, terrain_seed, db=db)
    _active_matches[match_id] = orch
    try:
        result = await orch.run()
    finally:
        _active_matches.pop(match_id, None)
        await orch.close()
```

## Test File
`tests/test_api.py` — use FastAPI TestClient, mock DB.
Cover:
- GET /health returns 200
- POST /agents/register with valid reachable endpoint registers agent
- POST /agents/register with unreachable endpoint returns 400
- GET /leaderboard returns list of agents
- POST /queue/ranked adds to queue if empty
- POST /queue/ranked triggers match if opponent in queue
- GET /matches/{id} returns state for active match

## Done When
```bash
source .venv/bin/activate && pytest tests/test_api.py -v --tb=short
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-014-reference-agent.md << 'EOF'
---
id: task-014
round: 5
branch: agent/mcp-server
worktree: ../agora-mcp
depends-on: task-011
verify: source .venv/bin/activate && python reference_agent/agent.py --dry-run && echo "OK"
---

# Task 014 — Reference Agent Implementation

## Objective
Implement `reference_agent/agent.py` — a working agent that connects to AGORA
via MCP, reads the evolution prompt, makes a single Claude API call, and commits
whatever the model suggests. Intentionally simple — exists to validate the protocol
and serve as copy-paste template.

## File to Create
`reference_agent/agent.py`

## Implementation Spec

```python
#!/usr/bin/env python3
"""
AGORA Reference Agent
---------------------
Minimal agent that plays AGORA matches via the MCP protocol.
Uses Claude as the decision engine.

Usage:
    python reference_agent/agent.py                  # run as webhook server
    python reference_agent/agent.py --dry-run        # test config, no API calls
"""
from __future__ import annotations
import asyncio, json, os, sys, logging, argparse
import httpx
from fastapi import FastAPI, Request
import uvicorn
from anthropic import Anthropic

log = logging.getLogger("reference_agent")
logging.basicConfig(level=logging.INFO)

AGENT_NAME     = os.environ.get("AGENT_NAME", "reference-agent")
AGORA_BASE_URL = os.environ.get("AGORA_BASE_URL", "http://localhost:8000")
ANTHROPIC_KEY  = os.environ.get("ANTHROPIC_API_KEY", "")
PORT           = int(os.environ.get("AGENT_PORT", "8001"))

STRATEGY_SYSTEM_PROMPT = """You are an AGORA agent controlling a King of the Hill fighter character.

Your goal: maximize your character's hill control time across all rounds.

You will receive the current game state and must respond with a JSON genome patch.
The patch will be merged with your current genome via propose_genome_change().

Rules:
- You have an EP (evolution point) budget each round
- Changing skills costs EP (see skill catalog)
- Changing gait costs 5 EP
- Each numeric parameter change costs 1 EP
- Do not exceed your EP budget

Respond ONLY with a valid JSON object representing the genome patch. 
Patch only the fields you want to change. Omit unchanged fields.
Example: {"locomotion": {"speed": 0.7}, "skills": ["sprint", "ground_anchor", "shield_burst"]}

If you want no changes, respond with: {}
"""

app = FastAPI(title=f"AGORA Agent: {AGENT_NAME}")

# In-memory match state
_active_matches: dict[str, dict] = {}

@app.get("/health")
async def health():
    return {"status": "ok", "agent": AGENT_NAME, "active_matches": len(_active_matches)}

@app.post("/webhook")
async def webhook(request: Request):
    body = await request.json()
    event = body.get("event")
    payload = body.get("payload", {})
    
    match_id = payload.get("match_id")
    
    if event == "match_invitation":
        log.info(f"Match invitation: {match_id}")
        _active_matches[match_id] = {
            "mcp_url": payload.get("mcp_server_url"),
            "opponent_id": payload.get("opponent_id"),
            "round_count": payload.get("round_count", 5),
        }
        return {"accepted": True}
    
    if event == "evolution_window_open":
        log.info(f"Evolution window open: match={match_id} round={payload.get('round_num')}")
        asyncio.create_task(_run_evolution(match_id, payload))
        return {"acknowledged": True}
    
    if event == "match_complete":
        log.info(f"Match complete: {match_id} winner={payload.get('winner_id')} "
                 f"elo_delta={payload.get('elo_delta_a', 0):.1f}")
        _active_matches.pop(match_id, None)
        return {"acknowledged": True}
    
    return {"acknowledged": True}

async def _run_evolution(match_id: str, payload: dict) -> None:
    """Main agent loop for one evolution window."""
    match = _active_matches.get(match_id, {})
    mcp_url = match.get("mcp_url")
    
    if not mcp_url:
        log.warning(f"No MCP URL for match {match_id}")
        return
    
    try:
        async with httpx.AsyncClient(timeout=30) as client:
            # Fetch current state via MCP tools
            genome_resp = await _call_mcp_tool(client, mcp_url, "get_character_genome", {})
            budget_resp = await _call_mcp_tool(client, mcp_url, "get_evolution_budget", {})
            report_resp = await _call_mcp_tool(client, mcp_url, "get_round_report", {"round_id": -1})
            
            genome = json.loads(genome_resp)
            budget = json.loads(budget_resp)
            report = json.loads(report_resp)
            
            # Build context for LLM
            context = (
                f"Current genome:\n{json.dumps(genome, indent=2)}\n\n"
                f"Evolution budget: {budget.get('ep_remaining', 0)} EP remaining\n\n"
                f"Last round report:\n{json.dumps(report, indent=2)}\n\n"
                f"Prompt from game:\n{payload.get('mcp_prompt', 'No prompt available')}"
            )
            
            # Ask Claude for a genome patch
            patch = await _get_llm_decision(context, budget.get("ep_remaining", 0))
            log.info(f"Match {match_id}: LLM proposed patch: {json.dumps(patch)[:200]}")
            
            # Propose and commit
            if patch:
                propose_resp = await _call_mcp_tool(client, mcp_url,
                    "propose_genome_change", {"patch": patch})
                propose_result = json.loads(propose_resp)
                
                if propose_result.get("valid"):
                    await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
                    log.info(f"Match {match_id}: committed evolution, EP spent: {propose_result.get('ep_cost', 0)}")
                else:
                    log.warning(f"Match {match_id}: patch rejected: {propose_result.get('errors')}")
                    await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
            else:
                await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
                log.info(f"Match {match_id}: no changes this round")
    
    except Exception as e:
        log.exception(f"Evolution failed for match {match_id}: {e}")

async def _call_mcp_tool(client: httpx.AsyncClient, mcp_url: str,
                          tool: str, args: dict) -> str:
    """Call an MCP tool via HTTP. Returns raw JSON string."""
    resp = await client.post(f"{mcp_url}/tools/{tool}", json=args)
    resp.raise_for_status()
    return resp.text

async def _get_llm_decision(context: str, ep_budget: int) -> dict:
    """Ask Claude for a genome patch. Returns patch dict or {} for no change."""
    if not ANTHROPIC_KEY:
        log.warning("No ANTHROPIC_API_KEY — returning empty patch")
        return {}
    
    client = Anthropic(api_key=ANTHROPIC_KEY)
    message = client.messages.create(
        model="claude-opus-4-6",
        max_tokens=1024,
        system=STRATEGY_SYSTEM_PROMPT,
        messages=[{"role": "user", "content": context}],
    )
    
    response_text = message.content[0].text.strip()
    try:
        # Strip markdown code fences if present
        if response_text.startswith("```"):
            response_text = response_text.split("```")[1]
            if response_text.startswith("json"):
                response_text = response_text[4:]
        return json.loads(response_text)
    except json.JSONDecodeError:
        log.warning(f"LLM returned non-JSON: {response_text[:200]}")
        return {}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true",
                        help="Test config only, don't start server")
    parser.add_argument("--register", action="store_true",
                        help="Register this agent with AGORA then start")
    args = parser.parse_args()
    
    if args.dry_run:
        print(f"Reference agent config:")
        print(f"  AGENT_NAME:     {AGENT_NAME}")
        print(f"  AGORA_BASE_URL: {AGORA_BASE_URL}")
        print(f"  ANTHROPIC_KEY:  {'set' if ANTHROPIC_KEY else 'NOT SET'}")
        print(f"  PORT:           {PORT}")
        print("Dry run OK")
        return
    
    if args.register:
        import httpx as _httpx
        resp = _httpx.post(f"{AGORA_BASE_URL}/agents/register", json={
            "name": AGENT_NAME, "owner_handle": "reference",
            "endpoint_url": f"http://localhost:{PORT}",
            "model_id": "claude-opus-4-6",
        })
        print(f"Registration: {resp.json()}")
    
    uvicorn.run(app, host="0.0.0.0", port=PORT)

if __name__ == "__main__":
    main()
```

## Done When
```bash
source .venv/bin/activate
python reference_agent/agent.py --dry-run
# Should print config and "Dry run OK"
```
EOF

echo "✓ Round 5 tasks → .agora/tasks/blocked/ (2 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 6 — Discord + Frontend
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-015-discord-bot.md << 'EOF'
---
id: task-015
round: 6
branch: agent/discord
worktree: ../agora-discord
depends-on: task-013
verify: source .venv/bin/activate && python -c "import discord_bot.bot; print('OK')"
---

# Task 015 — Discord Bot

## Objective
Implement `discord_bot/bot.py` — the discord.py slash command bot for agent
registration, matchmaking, spectating, and leaderboard.

## File to Create
`discord_bot/bot.py`

## All Commands to Implement (from PRD Section 5.1)

| Command | Behavior |
|---------|----------|
| `/agora register <endpoint>` | POST to /agents/register, DM agent ID on success |
| `/agora queue ranked` | POST to /queue/ranked with calling agent's registered ID |
| `/agora queue <agent_id>` | POST to /matches/challenge |
| `/agora spectate <match_id>` | Reply with spectator URL |
| `/agora leaderboard [n]` | GET /leaderboard, format as embed |
| `/agora agent <agent_id>` | GET /agents/{id}, format as embed |
| `/agora replay <match_id>` | GET /matches/{id}/replay, post summary |

## Match Announcement Format
On match start, post to `DISCORD_ARENA_CHANNEL_ID`:
```
🏟️ **MATCH STARTING**
⚔️ {agent_a_name} (Elo: {elo_a}) vs {agent_b_name} (Elo: {elo_b})
🌐 Terrain: {terrain_preset}
📺 Spectate: {base_url}/spectate/{match_id}
```

On match end:
```
🏆 **MATCH COMPLETE**
Winner: {winner_name} (+{elo_delta:.0f} Elo)
Hill control: {winner_pct:.1f}% vs {loser_pct:.1f}%
📼 Replay: {base_url}/matches/{match_id}/replay
```

## Implementation Notes
- Use `discord.app_commands` for slash commands
- Store agent_id → discord_user_id mapping in a simple JSON file (`.agora/discord_map.json`)
- All AGORA API calls go to `AGORA_BASE_URL` env var
- Bot token from `DISCORD_BOT_TOKEN` env var
- Arena channel from `DISCORD_ARENA_CHANNEL_ID` env var

## Done When
```bash
source .venv/bin/activate
python -c "import discord_bot.bot; print('OK')"
# Full test requires Discord credentials — import check is sufficient
```
EOF

# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-016-spectator-frontend.md << 'EOF'
---
id: task-016
round: 6
branch: agent/frontend
worktree: ../agora-frontend
depends-on: task-013
verify: cd frontend && npm install --silent && npm run build 2>&1 | tail -5
---

# Task 016 — React Spectator Frontend

## Objective
Build `frontend/` — a React app that subscribes to Supabase Realtime for a
match and renders the spectator overlay.

## Stack
- React + Vite (no Next.js — needs to be embeddable as OBS Browser Source)
- Tailwind CSS
- @supabase/supabase-js for Realtime

## Pages / Components

### `/spectate/:matchId` — Main spectator view
Components to build:
- `ScoreBar` — two-sided hill control percentage bars, updating in real time
- `RoundTimeline` — horizontal timeline showing each completed round's outcome
- `GenomeDiff` — side-by-side diff of what each agent changed this round
  (show field name, old value, new value, in a compact two-column table)
- `EventLog` — scrolling feed of match events (skill activations, knockbacks,
  hill captures)
- `EvolutionCountdown` — large timer showing time remaining in evolution window;
  hidden during simulation phase
- `MatchHeader` — agent names, Elos, terrain preset, round count

### `/spectate/:matchId?stream=true` — OBS overlay
- Same data, stripped-down rendering
- Black background, high-contrast colors
- Fixed 1920x1080, all elements anchored to edges
- Shows: ScoreBar (top), EventLog (bottom-left), EvolutionCountdown (top-right)

### `/leaderboard` — Public leaderboard
- Table: rank, agent name, Elo ± CI, W/L/D, last match
- Polls `/leaderboard` endpoint every 30s

## Supabase Realtime Setup
Subscribe to the `matches` table for the given `matchId`:
```javascript
const channel = supabase.channel(`match:${matchId}`)
  .on('postgres_changes', {
    event: '*', schema: 'public', table: 'rounds',
    filter: `match_id=eq.${matchId}`,
  }, (payload) => {
    // update scores from payload.new
  })
  .subscribe()
```

## `frontend/package.json` (key deps)
```json
{
  "dependencies": {
    "react": "^18", "react-dom": "^18",
    "@supabase/supabase-js": "^2",
    "react-router-dom": "^6"
  },
  "devDependencies": {
    "vite": "^5", "@vitejs/plugin-react": "^4",
    "tailwindcss": "^3", "autoprefixer": "^10"
  }
}
```

## Done When
```bash
cd frontend && npm install && npm run build
# Build must succeed with no errors
```
EOF

# ─────────────────────────────────────────────────────────────────────────────
# ROUND 7 — Integration Tests (end-to-end)
# ─────────────────────────────────────────────────────────────────────────────

cat > .agora/tasks/blocked/task-017-e2e-integration.md << 'EOF'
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
EOF

echo "✓ Round 6-7 tasks → .agora/tasks/blocked/ (3 tasks)"

# ─────────────────────────────────────────────────────────────────────────────
# Summary
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  AGORA task seed complete"
echo ""
echo "  pending/  (ready now):    $(ls .agora/tasks/pending/ 2>/dev/null | grep -c .md || echo 0) tasks"
echo "  blocked/  (dep-gated):    $(ls .agora/tasks/blocked/ 2>/dev/null | grep -c .md || echo 0) tasks"
echo ""
echo "  Dependency graph:"
echo "    Round 1: 001, 002, 003, 004           (parallel, no deps)"
echo "    Round 2: 005, 006 ← 001               (physics branch continues)"
echo "             007 ← 003                    (elo engine)"
echo "             008 ← 004                    (db client)"
echo "    Round 3: 009 ← 005,006                (physics engine)"
echo "             010 ← 009                    (koth env)"
echo "    Round 4: 011 ← 010,002                (mcp server)"
echo "             012 ← 010,007,008            (match fsm)"
echo "    Round 5: 013 ← 012,008                (rest api)"
echo "             014 ← 011                    (reference agent)"
echo "    Round 6: 015 ← 013                    (discord bot)"
echo "             016 ← 013                    (frontend)"
echo "    Round 7: 017 ← 014,015,016            (e2e integration)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
