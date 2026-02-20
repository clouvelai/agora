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

COMPLETE: 2026-02-20T03:43:35Z
