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
COMPLETE: 2026-02-20T03:46:21Z
