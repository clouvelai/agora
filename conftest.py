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
