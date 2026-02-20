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
2026-02-20T03:37:14Z — moved to active
COMPLETE: 2026-02-20T03:40:32Z

## REQUEUE 2026-02-20T03:40:33Z
### Verification output:
```
============================= test session starts ==============================
platform darwin -- Python 3.13.1, pytest-9.0.2, pluggy-1.6.0 -- /Users/samuelclark/Desktop/koth/.venv/bin/python3.13
cachedir: .pytest_cache
rootdir: /Users/samuelclark/Desktop/koth
plugins: anyio-4.12.1, asyncio-1.3.0, cov-7.0.0
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=None, asyncio_default_test_loop_scope=function
collecting ... ERROR: file or directory not found: tests/test_genome.py

collected 0 items

============================ no tests ran in 0.00s =============================
```
### Fix the above issues and re-submit to .agora/tasks/review/
