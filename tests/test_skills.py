"""Tests for core.environments.koth.skills — Skills Registry + Runtime."""

from core.environments.koth.skills import (
    SKILL_CATALOG,
    SkillDefinition,
    SkillEffect,
    SkillManager,
    TriggerCondition,
    get_skill_catalog_summary,
)

EXPECTED_SKILLS = {"shield_burst", "sprint", "ground_anchor", "quake", "leech", "roller_form"}

REQUIRED_SUMMARY_KEYS = {
    "skill_id", "display_name", "ep_unlock_cost", "cooldown_s",
    "duration_s", "trigger", "trigger_range_m", "effect",
}

REQUIRED_EFFECT_KEYS = {
    "knockback_force", "speed_multiplier", "displacement_immunity",
    "anchor_agent", "steal_ep",
}


class TestSkillCatalog:
    def test_catalog_has_all_six_skills(self):
        assert set(SKILL_CATALOG.keys()) == EXPECTED_SKILLS

    def test_all_entries_are_skill_definitions(self):
        for skill in SKILL_CATALOG.values():
            assert isinstance(skill, SkillDefinition)


class TestGetSkillCatalogSummary:
    def test_returns_list_of_dicts(self):
        summary = get_skill_catalog_summary()
        assert isinstance(summary, list)
        assert len(summary) == 6

    def test_each_dict_has_required_keys(self):
        for entry in get_skill_catalog_summary():
            assert REQUIRED_SUMMARY_KEYS.issubset(entry.keys())

    def test_effect_sub_dict_has_required_keys(self):
        for entry in get_skill_catalog_summary():
            assert REQUIRED_EFFECT_KEYS.issubset(entry["effect"].keys())


class TestSkillManagerNoTriggers:
    def test_tick_returns_empty_when_no_triggers(self):
        mgr = SkillManager("agent-1", ["ground_anchor", "quake"])
        # not on hill, no collision — neither on-hill skill should fire
        fired = mgr.tick(on_hill=False, contested=False, opponent_dist=50.0, collision=False)
        assert fired == []


class TestShieldBurst:
    def test_fires_when_opponent_within_range(self):
        mgr = SkillManager("agent-1", ["shield_burst"])
        fired = mgr.tick(on_hill=False, contested=False, opponent_dist=0.5, collision=False)
        assert len(fired) == 1
        assert fired[0].knockback_force == 500.0
        assert fired[0].displacement_immunity is True


class TestSprint:
    def test_fires_when_hill_unoccupied_and_not_on_hill(self):
        mgr = SkillManager("agent-1", ["sprint"])
        # not on hill, opponent far (> trigger_range of 3.0)
        fired = mgr.tick(on_hill=False, contested=False, opponent_dist=10.0, collision=False)
        assert len(fired) == 1
        assert fired[0].speed_multiplier == 3.0


class TestGroundAnchor:
    def test_fires_when_on_contested_hill(self):
        mgr = SkillManager("agent-1", ["ground_anchor"])
        fired = mgr.tick(on_hill=True, contested=True, opponent_dist=0.5, collision=False)
        assert len(fired) == 1
        assert fired[0].displacement_immunity is True
        assert fired[0].anchor_agent is True


class TestQuake:
    def test_fires_after_300_consecutive_hold_ticks(self):
        mgr = SkillManager("agent-1", ["quake"])
        # Simulate 300 ticks on uncontested hill — quake hold_duration is 300
        for _ in range(299):
            fired = mgr.tick(on_hill=True, contested=False, opponent_dist=10.0, collision=False)
            assert fired == []
        # Tick 300 should trigger (hold counter reaches 300)
        fired = mgr.tick(on_hill=True, contested=False, opponent_dist=10.0, collision=False)
        assert len(fired) == 1
        assert fired[0].knockback_force == 800.0


class TestCooldown:
    def test_cooldown_prevents_immediate_refire(self):
        mgr = SkillManager("agent-1", ["shield_burst"])
        # First fire
        fired = mgr.tick(on_hill=False, contested=False, opponent_dist=0.5, collision=False)
        assert len(fired) == 1
        # Immediately try again — should be on cooldown
        fired = mgr.tick(on_hill=False, contested=False, opponent_dist=0.5, collision=False)
        assert fired == []


class TestGetActiveModifiers:
    def test_merged_speed_multiplier(self):
        mgr = SkillManager("agent-1", ["sprint"])
        # Trigger sprint
        mgr.tick(on_hill=False, contested=False, opponent_dist=10.0, collision=False)
        mods = mgr.get_active_modifiers()
        assert mods.speed_multiplier == 3.0

    def test_displacement_immunity_during_ground_anchor(self):
        mgr = SkillManager("agent-1", ["ground_anchor"])
        # Trigger ground_anchor
        mgr.tick(on_hill=True, contested=True, opponent_dist=0.5, collision=False)
        mods = mgr.get_active_modifiers()
        assert mods.displacement_immunity is True
        assert mods.anchor_agent is True
