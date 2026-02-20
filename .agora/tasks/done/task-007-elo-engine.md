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
COMPLETE: 2026-02-20T03:43:35Z
