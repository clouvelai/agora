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
2026-02-20T03:37:14Z — moved to active
COMPLETE: 2026-02-20T03:39:33Z

## REQUEUE 2026-02-20T03:39:51Z
### Verification output:
```

no tests collected in 0.00s
```
### Fix the above issues and re-submit to .agora/tasks/review/
