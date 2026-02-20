"""Tests for core/environments/koth/physics.py — PyBullet physics wrapper."""
from __future__ import annotations

import pytest

from core.environments.koth.genome import CharacterGenome
from core.environments.koth.terrain import TerrainGenerator
from core.environments.koth.physics import (
    CharacterState,
    PhysicsSimulation,
    SimulationResult,
)

pybullet = pytest.importorskip("pybullet", reason="pybullet not installed")


@pytest.fixture
def default_genomes() -> tuple[CharacterGenome, CharacterGenome]:
    return CharacterGenome.default(), CharacterGenome.default()


@pytest.fixture
def terrain():
    return TerrainGenerator().generate(seed=42)


@pytest.fixture
def short_sim(default_genomes, terrain) -> PhysicsSimulation:
    return PhysicsSimulation(default_genomes[0], default_genomes[1], terrain)


# --- Integration tests (require pybullet) ---


@pytest.mark.integration
class TestSimulationRuns:
    def test_runs_without_error(self, short_sim: PhysicsSimulation):
        """PhysicsSimulation runs a short sim (60 ticks) without raising."""
        result = short_sim.run(duration_ticks=60)
        assert isinstance(result, SimulationResult)

    def test_total_ticks_correct(self, short_sim: PhysicsSimulation):
        """SimulationResult.total_ticks matches requested duration."""
        result = short_sim.run(duration_ticks=60)
        assert result.total_ticks == 60

    def test_control_ticks_sum(self, short_sim: PhysicsSimulation):
        """control_a + control_b + contested == total_ticks."""
        result = short_sim.run(duration_ticks=60)
        total = (
            result.agent_a_control_ticks
            + result.agent_b_control_ticks
            + result.contested_ticks
        )
        # Ticks where neither is on hill are not counted, so total <= total_ticks
        assert total <= result.total_ticks

    def test_states_sampled_every_10_ticks(self, short_sim: PhysicsSimulation):
        """States are sampled every 10 ticks."""
        result = short_sim.run(duration_ticks=60)
        expected_samples = 60 // 10  # ticks 0, 10, 20, 30, 40, 50
        assert len(result.agent_a_states) == expected_samples
        assert len(result.agent_b_states) == expected_samples

    def test_states_have_correct_shape(self, short_sim: PhysicsSimulation):
        """Each sampled state has all expected fields."""
        result = short_sim.run(duration_ticks=60)
        for state in result.agent_a_states:
            assert isinstance(state, CharacterState)
            assert len(state.position) == 3
            assert len(state.velocity) == 3
            assert isinstance(state.on_hill, bool)
            assert isinstance(state.hill_dist, float)
            assert isinstance(state.last_collision, bool)


@pytest.mark.integration
class TestDeterminism:
    def test_same_inputs_same_result(self):
        """Same genomes + same terrain seed produce identical results."""
        terrain = TerrainGenerator().generate(seed=42)

        sim1 = PhysicsSimulation(
            CharacterGenome.default(), CharacterGenome.default(), terrain,
        )
        result1 = sim1.run(duration_ticks=60)

        terrain2 = TerrainGenerator().generate(seed=42)
        sim2 = PhysicsSimulation(
            CharacterGenome.default(), CharacterGenome.default(), terrain2,
        )
        result2 = sim2.run(duration_ticks=60)

        assert result1.agent_a_control_ticks == result2.agent_a_control_ticks
        assert result1.agent_b_control_ticks == result2.agent_b_control_ticks
        assert result1.contested_ticks == result2.contested_ticks
        assert result1.total_ticks == result2.total_ticks

        # Check sampled state positions match
        for s1, s2 in zip(result1.agent_a_states, result2.agent_a_states):
            assert s1.position == pytest.approx(s2.position, abs=1e-6)
            assert s1.velocity == pytest.approx(s2.velocity, abs=1e-6)


@pytest.mark.integration
class TestCloseMethod:
    def test_close_after_run(self, default_genomes, terrain):
        """close() can be called after run() without error."""
        sim = PhysicsSimulation(default_genomes[0], default_genomes[1], terrain)
        sim.run(duration_ticks=30)
        # run() calls close() internally, calling again should be safe
        sim.close()

    def test_close_idempotent(self, default_genomes, terrain):
        """Calling close() multiple times does not raise."""
        sim = PhysicsSimulation(default_genomes[0], default_genomes[1], terrain)
        sim.run(duration_ticks=30)
        sim.close()
        sim.close()
        sim.close()

    def test_close_without_run(self, default_genomes, terrain):
        """close() on a simulation that was never run does not raise."""
        sim = PhysicsSimulation(default_genomes[0], default_genomes[1], terrain)
        sim.close()


@pytest.mark.integration
class TestEventsAndResults:
    def test_events_is_list(self, short_sim: PhysicsSimulation):
        result = short_sim.run(duration_ticks=60)
        assert isinstance(result.events, list)

    def test_longer_sim_produces_more_samples(self, default_genomes, terrain):
        sim = PhysicsSimulation(default_genomes[0], default_genomes[1], terrain)
        result = sim.run(duration_ticks=120)
        assert len(result.agent_a_states) == 12  # 120 / 10
        assert result.total_ticks == 120
