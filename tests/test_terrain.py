"""Tests for core/environments/koth/terrain.py — procedural terrain generator."""
from __future__ import annotations

import math

import pytest

from core.environments.koth.terrain import (
    ArenaLayout,
    HillZone,
    Obstacle,
    TerrainGenerator,
    TerrainPreset,
)


@pytest.fixture
def generator() -> TerrainGenerator:
    return TerrainGenerator()


# --- Determinism ---

class TestDeterminism:
    def test_same_seed_produces_identical_layout(self, generator: TerrainGenerator):
        layout_a = generator.generate(seed=42)
        layout_b = generator.generate(seed=42)

        assert layout_a.seed == layout_b.seed
        assert layout_a.preset == layout_b.preset
        assert layout_a.arena_width == layout_b.arena_width
        assert layout_a.arena_depth == layout_b.arena_depth
        assert layout_a.hill.center_x == layout_b.hill.center_x
        assert layout_a.hill.center_z == layout_b.hill.center_z
        assert layout_a.hill.radius == layout_b.hill.radius
        assert layout_a.hill.elevation == layout_b.hill.elevation
        assert len(layout_a.obstacles) == len(layout_b.obstacles)
        for oa, ob in zip(layout_a.obstacles, layout_b.obstacles):
            assert oa.x == ob.x
            assert oa.z == ob.z
            assert oa.width == ob.width
            assert oa.height == ob.height
            assert oa.depth == ob.depth
        assert layout_a.spawn_a == layout_b.spawn_a
        assert layout_a.spawn_b == layout_b.spawn_b

    def test_different_seeds_produce_different_layouts(self, generator: TerrainGenerator):
        layout_a = generator.generate(seed=1)
        layout_b = generator.generate(seed=9999)

        # At least one key property should differ
        differs = (
            layout_a.preset != layout_b.preset
            or layout_a.arena_width != layout_b.arena_width
            or layout_a.hill.center_x != layout_b.hill.center_x
            or layout_a.hill.center_z != layout_b.hill.center_z
            or len(layout_a.obstacles) != len(layout_b.obstacles)
        )
        assert differs, "Two different seeds produced identical layouts"


# --- Preset coverage ---

class TestPresets:
    def test_all_presets_produce_valid_layouts(self, generator: TerrainGenerator):
        """Generate many seeds and ensure every preset is reachable and valid."""
        seen_presets: set[TerrainPreset] = set()
        for seed in range(200):
            layout = generator.generate(seed)
            seen_presets.add(layout.preset)

            # Basic validity
            assert layout.arena_width > 0
            assert layout.arena_depth > 0
            assert layout.hill.radius > 0

        assert seen_presets == set(TerrainPreset), (
            f"Not all presets reached; missing: {set(TerrainPreset) - seen_presets}"
        )

    @pytest.mark.parametrize("preset", list(TerrainPreset))
    def test_preset_config_exists(self, preset: TerrainPreset):
        assert preset in TerrainGenerator.PRESETS
        cfg = TerrainGenerator.PRESETS[preset]
        assert "arena" in cfg
        assert "hill_elev" in cfg
        assert "obstacles" in cfg


# --- Approach vectors ---

class TestApproachVectors:
    def test_approach_vectors_normalized(self, generator: TerrainGenerator):
        for seed in range(50):
            layout = generator.generate(seed)
            vectors = layout.approach_vectors()

            assert "agent_a" in vectors
            assert "agent_b" in vectors

            for key in ("agent_a", "agent_b"):
                vx, vz = vectors[key]
                magnitude = math.sqrt(vx**2 + vz**2)
                assert magnitude == pytest.approx(1.0, abs=1e-6), (
                    f"seed={seed}, {key}: magnitude={magnitude}"
                )

    def test_approach_vectors_point_toward_hill(self, generator: TerrainGenerator):
        layout = generator.generate(seed=42)
        vectors = layout.approach_vectors()

        # Agent A spawns at left side, hill is near center → vector x should be positive
        ax, _ = vectors["agent_a"]
        assert ax > 0, "Agent A approach vector should point toward hill (positive x)"

        # Agent B spawns at right side → vector x should be negative
        bx, _ = vectors["agent_b"]
        assert bx < 0, "Agent B approach vector should point toward hill (negative x)"


# --- to_analysis_dict ---

class TestAnalysisDict:
    def test_contains_all_expected_keys(self, generator: TerrainGenerator):
        layout = generator.generate(seed=42)
        d = layout.to_analysis_dict()

        expected_keys = {
            "preset", "arena_size", "hill", "obstacle_count",
            "spawn_distance_to_hill", "approach_vectors", "notes",
        }
        assert set(d.keys()) == expected_keys

    def test_hill_subkeys(self, generator: TerrainGenerator):
        layout = generator.generate(seed=42)
        d = layout.to_analysis_dict()

        assert "center" in d["hill"]
        assert "radius" in d["hill"]
        assert "elevation" in d["hill"]
        assert len(d["hill"]["center"]) == 2

    def test_spawn_distance_positive(self, generator: TerrainGenerator):
        layout = generator.generate(seed=42)
        d = layout.to_analysis_dict()

        assert d["spawn_distance_to_hill"]["agent_a"] > 0
        assert d["spawn_distance_to_hill"]["agent_b"] > 0

    def test_preset_value_is_string(self, generator: TerrainGenerator):
        layout = generator.generate(seed=42)
        d = layout.to_analysis_dict()
        assert isinstance(d["preset"], str)
        assert d["preset"] == layout.preset.value


# --- Terrain notes ---

class TestTerrainNotes:
    def test_elevated_hill_note(self):
        layout = ArenaLayout(
            seed=0,
            preset=TerrainPreset.ELEVATED_HILL,
            arena_width=20,
            arena_depth=20,
            hill=HillZone(center_x=10, center_z=10, radius=2.5, elevation=2.0),
            obstacles=[],
            spawn_a=(2.0, 10.0),
            spawn_b=(18.0, 10.0),
        )
        notes = layout._terrain_notes()
        assert any("Elevated hill" in n for n in notes)

    def test_cluttered_note(self):
        obstacles = [
            Obstacle(x=5, z=5, width=1, height=1, depth=1)
            for _ in range(8)
        ]
        layout = ArenaLayout(
            seed=0,
            preset=TerrainPreset.CLUTTERED,
            arena_width=20,
            arena_depth=20,
            hill=HillZone(center_x=10, center_z=10, radius=2.5, elevation=0.5),
            obstacles=obstacles,
            spawn_a=(2.0, 10.0),
            spawn_b=(18.0, 10.0),
        )
        notes = layout._terrain_notes()
        assert any("Cluttered terrain" in n for n in notes)

    def test_small_arena_note(self):
        layout = ArenaLayout(
            seed=0,
            preset=TerrainPreset.ARENA_SMALL,
            arena_width=12,
            arena_depth=12,
            hill=HillZone(center_x=6, center_z=6, radius=2.5, elevation=0.0),
            obstacles=[],
            spawn_a=(2.0, 6.0),
            spawn_b=(10.0, 6.0),
        )
        notes = layout._terrain_notes()
        assert any("Small arena" in n for n in notes)

    def test_large_arena_note(self):
        layout = ArenaLayout(
            seed=0,
            preset=TerrainPreset.FLAT_OPEN,
            arena_width=30,
            arena_depth=30,
            hill=HillZone(center_x=15, center_z=15, radius=2.5, elevation=0.0),
            obstacles=[],
            spawn_a=(2.0, 15.0),
            spawn_b=(28.0, 15.0),
        )
        notes = layout._terrain_notes()
        assert any("Large arena" in n for n in notes)

    def test_no_notes_for_medium_arena(self):
        layout = ArenaLayout(
            seed=0,
            preset=TerrainPreset.ELEVATED_HILL,
            arena_width=20,
            arena_depth=20,
            hill=HillZone(center_x=10, center_z=10, radius=2.5, elevation=0.5),
            obstacles=[Obstacle(x=5, z=5, width=1, height=1, depth=1)],
            spawn_a=(2.0, 10.0),
            spawn_b=(18.0, 10.0),
        )
        notes = layout._terrain_notes()
        # 20m width: not small (<15) and not large (>25)
        # elevation 0.5: not elevated (>1.5)
        # 1 obstacle: not cluttered (>6)
        assert len(notes) == 0


# --- Spawn bounds ---

class TestSpawnBounds:
    def test_spawn_points_inside_arena(self, generator: TerrainGenerator):
        for seed in range(100):
            layout = generator.generate(seed)

            ax, az = layout.spawn_a
            assert 0 <= ax <= layout.arena_width, f"seed={seed}: spawn_a x={ax} out of bounds"
            assert 0 <= az <= layout.arena_depth, f"seed={seed}: spawn_a z={az} out of bounds"

            bx, bz = layout.spawn_b
            assert 0 <= bx <= layout.arena_width, f"seed={seed}: spawn_b x={bx} out of bounds"
            assert 0 <= bz <= layout.arena_depth, f"seed={seed}: spawn_b z={bz} out of bounds"
