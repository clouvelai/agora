"""Tests for CharacterGenome schema and GenomeValidator."""
import pytest
from pydantic import ValidationError

from core.environments.koth.genome import (
    BehaviorWeights,
    CharacterGenome,
    GaitType,
    GenomeValidator,
    Locomotion,
    Morphology,
    SkillId,
    SKILL_EP_COSTS,
)


# ── Helpers ───────────────────────────────────────────────────────────────────

def _default_morphology(**overrides) -> dict:
    base = dict(
        limb_count=4,
        limb_lengths=[1.0, 1.0, 0.8, 0.8],
        mass_ratios=[0.3, 0.3, 0.2, 0.2],
        joint_stiffness=0.5,
    )
    base.update(overrides)
    return base


def _default_locomotion(**overrides) -> dict:
    base = dict(gait="quadruped", speed=0.5, hill_aggressiveness=0.5, recovery_speed=0.5)
    base.update(overrides)
    return base


def _default_behavior(**overrides) -> dict:
    base = dict(hill_seek=0.4, hill_hold=0.3, opponent_disrupt=0.2, self_preserve=0.1)
    base.update(overrides)
    return base


def _default_genome_dict(**overrides) -> dict:
    base = dict(
        morphology=_default_morphology(),
        locomotion=_default_locomotion(),
        skills=["sprint", "ground_anchor", None],
        behavior_weights=_default_behavior(),
    )
    base.update(overrides)
    return base


# ── CharacterGenome.default() ────────────────────────────────────────────────

class TestDefaultGenome:
    def test_default_instantiates(self):
        g = CharacterGenome.default()
        assert g.locomotion.gait == GaitType.QUADRUPED
        assert g.morphology.limb_count == 4
        assert len(g.skills) == 3

    def test_default_is_valid(self):
        """CharacterGenome.default() returns a valid genome (no ValidationError)."""
        g = CharacterGenome.default()
        # Re-validate round-trip through dict
        CharacterGenome.model_validate(g.model_dump())


# ── Morphology validation ────────────────────────────────────────────────────

class TestMorphologyValidation:
    def test_mass_ratios_sum_not_one(self):
        with pytest.raises(ValidationError, match="mass_ratios must sum to 1.0"):
            CharacterGenome.model_validate(
                _default_genome_dict(morphology=_default_morphology(mass_ratios=[0.5, 0.5, 0.5, 0.5]))
            )

    def test_mass_ratios_length_mismatch(self):
        with pytest.raises(ValidationError, match="mass_ratios length"):
            CharacterGenome.model_validate(
                _default_genome_dict(morphology=_default_morphology(mass_ratios=[0.5, 0.5]))
            )

    def test_limb_lengths_length_mismatch(self):
        with pytest.raises(ValidationError, match="limb_lengths length"):
            CharacterGenome.model_validate(
                _default_genome_dict(morphology=_default_morphology(limb_lengths=[1.0, 1.0]))
            )

    def test_limb_length_out_of_range_low(self):
        with pytest.raises(ValidationError, match="out of range"):
            CharacterGenome.model_validate(
                _default_genome_dict(
                    morphology=_default_morphology(limb_lengths=[0.1, 1.0, 0.8, 0.8])
                )
            )

    def test_limb_length_out_of_range_high(self):
        with pytest.raises(ValidationError, match="out of range"):
            CharacterGenome.model_validate(
                _default_genome_dict(
                    morphology=_default_morphology(limb_lengths=[3.0, 1.0, 0.8, 0.8])
                )
            )

    def test_joint_stiffness_out_of_range(self):
        with pytest.raises(ValidationError, match="joint_stiffness"):
            CharacterGenome.model_validate(
                _default_genome_dict(morphology=_default_morphology(joint_stiffness=2.0))
            )


# ── BehaviorWeights validation ────────────────────────────────────────────────

class TestBehaviorWeightsValidation:
    def test_behavior_weights_sum_not_one(self):
        with pytest.raises(ValidationError, match="behavior_weights must sum to 1.0"):
            CharacterGenome.model_validate(
                _default_genome_dict(
                    behavior_weights=dict(
                        hill_seek=0.5, hill_hold=0.5, opponent_disrupt=0.5, self_preserve=0.5
                    )
                )
            )


# ── Skills validation ────────────────────────────────────────────────────────

class TestSkillsValidation:
    def test_skills_wrong_length(self):
        with pytest.raises(ValidationError, match="skills must have exactly 3 slots"):
            CharacterGenome.model_validate(
                _default_genome_dict(skills=["sprint"])
            )

    def test_invalid_skill_name(self):
        with pytest.raises(ValidationError):
            CharacterGenome.model_validate(
                _default_genome_dict(skills=["sprint", "nonexistent_skill", None])
            )


# ── GenomeValidator ───────────────────────────────────────────────────────────

class TestGenomeValidator:
    def setup_method(self):
        self.validator = GenomeValidator()
        self.base = CharacterGenome.default()

    def test_valid_patch_within_budget(self):
        patch = {"locomotion": {"speed": 0.8}}
        result = self.validator.validate_patch(self.base, patch, ep_budget=10)
        assert result.valid is True
        assert result.ep_cost == 1
        assert result.projected is not None
        assert result.projected.locomotion.speed == 0.8

    def test_patch_exceeding_budget(self):
        patch = {"locomotion": {"gait": "bipedal", "speed": 0.9}}
        result = self.validator.validate_patch(self.base, patch, ep_budget=1)
        assert result.valid is False
        assert any("exceeds budget" in e for e in result.errors)

    def test_skill_unlock_cost(self):
        """New skill unlock costs match SKILL_EP_COSTS."""
        patch = {"skills": ["sprint", "leech", None]}
        result = self.validator.validate_patch(self.base, patch, ep_budget=50)
        assert result.valid is True
        assert result.ep_cost == SKILL_EP_COSTS[SkillId.LEECH]  # 14

    def test_gait_change_costs_5ep(self):
        patch = {"locomotion": {"gait": "bipedal"}}
        result = self.validator.validate_patch(self.base, patch, ep_budget=50)
        assert result.valid is True
        assert result.ep_cost == 5

    def test_limb_add_cost(self):
        """Adding limbs: 3 EP per limb added + 1 EP for limb_lengths + 1 EP for mass_ratios."""
        patch = {
            "morphology": {
                "limb_count": 6,
                "limb_lengths": [1.0, 1.0, 0.8, 0.8, 0.5, 0.5],
                "mass_ratios": [0.2, 0.2, 0.15, 0.15, 0.15, 0.15],
            }
        }
        result = self.validator.validate_patch(self.base, patch, ep_budget=50)
        assert result.valid is True
        # 2 limbs added * 3 = 6, + 1 (limb_lengths) + 1 (mass_ratios) = 8
        assert result.ep_cost == 8

    def test_empty_patch_zero_cost(self):
        result = self.validator.validate_patch(self.base, {}, ep_budget=0)
        assert result.valid is True
        assert result.ep_cost == 0
        assert result.projected is not None
