# AGORA — MVP Rendering v1: 2D Arena Replay

## Problem
The spectator page shows a data dashboard (scores, events, round timeline) but **no visual rendering of the physics simulation**. Users expect to see agents moving on a hill — that's the core of King of the Hill.

## Current Gaps

### Gap 1: State data is thrown away
The PyBullet engine produces **360 position samples per agent per round** (`CharacterState` with x,y,z, velocity, on_hill, collision flags), but `_build_round_report()` in `env.py` only stores aggregate stats. The position timeline never makes it to the DB.

**Where data is produced:** `core/environments/koth/physics.py:298-301`
```python
if tick % 10 == 0:
    states_a.append(state_a)
    states_b.append(state_b)
```

**Where data is dropped:** `core/environments/koth/env.py:283-299`
```python
def _build_round_report(self, result, round_num, a_id, b_id):
    return {
        "round_id": round_num,
        "hill_control": {...},  # aggregate stats only
        "events": result.events,
        "genome_snapshot": {...},
        # ← NO states included
    }
```

### Gap 2: Terrain layout not stored
The `ArenaLayout` (arena bounds, hill circle, obstacles, spawn points) is deterministic from seed but isn't serialized into the match record or round report. The frontend has no way to reconstruct the arena.

**Terrain structure** (`core/environments/koth/terrain.py`):
- `ArenaLayout`: arena_width, arena_depth
- `HillZone`: center_x, center_z, radius, elevation
- `Obstacle[]`: x, z, width, height, depth
- `spawn_a`, `spawn_b`: (x, z) tuples

### Gap 3: No frontend renderer
No component exists to render the arena or agents visually. The frontend has React 18, Tailwind, and plain Vite — no canvas or 3D libraries.

---

## Available Data (per `CharacterState`)

Each state sample contains:
| Field | Type | Use for 2D rendering |
|-------|------|---------------------|
| `position` | `(x, y, z)` | **Yes** — `pos[0]` = arena x, `pos[1]` = arena z (top-down) |
| `velocity` | `(vx, vy, vz)` | Optional — velocity trails |
| `on_hill` | `bool` | **Yes** — glow effect when on hill |
| `hill_dist` | `float` | No — derivable from position |
| `energy_used` | `float` | Optional — energy bar |
| `last_collision` | `bool` | **Yes** — flash on collision |

**Sampling rate:** Every 10 ticks at 60Hz = 6 samples/sec = 360 samples per 60s round
**Data size per round:** ~4KB JSON (positions + booleans only)

---

## Proposed Plan

### 1. Store state data + terrain in `report_json`

**File:** `core/environments/koth/env.py` — `_build_round_report()`

Add two keys to the existing report dict:

```python
"states": {
    "a": [{"pos": [s.position[0], s.position[1]], "on_hill": s.on_hill, "collision": s.last_collision} for s in result.agent_a_states],
    "b": [{"pos": [s.position[0], s.position[1]], "on_hill": s.on_hill, "collision": s.last_collision} for s in result.agent_b_states],
},
"terrain": {
    "width": self._terrain.arena_width,
    "depth": self._terrain.arena_depth,
    "hill": {"cx": self._terrain.hill.center_x, "cz": self._terrain.hill.center_z, "r": self._terrain.hill.radius},
    "obstacles": [{"x": o.x, "z": o.z, "w": o.width, "d": o.depth} for o in self._terrain.obstacles],
    "spawn_a": list(self._terrain.spawn_a),
    "spawn_b": list(self._terrain.spawn_b),
},
```

Only `pos[0]` (x) and `pos[1]` (PyBullet Y = terrain z) stored — that's the top-down plane. No height or velocity needed for 2D. No DB schema change needed (`report_json` is already `jsonb`).

### 2. Build `ArenaView.jsx` — 2D canvas replay component

**File:** `frontend/src/components/ArenaView.jsx` (new)

HTML5 Canvas (no extra deps) rendering:
- **Arena**: Gray bordered rectangle, scaled to fit component
- **Hill**: Translucent green circle at `(hill.cx, hill.cz)` with radius `hill.r`
- **Obstacles**: Dark gray rectangles
- **Spawn points**: Small faded markers
- **Agents**: Colored circles (cyan A, rose B, radius ~0.4m scaled)
  - Glow when `on_hill === true`
  - Flash when `collision === true`

**Playback:**
- Steps through 360 samples per round using `requestAnimationFrame`
- Default 4x speed (~9 seconds per round)
- Controls: Play/Pause, speed selector (1x/2x/4x/8x), frame scrubber
- Round selector tabs

**Coordinate mapping:**
- Terrain (x, z) → Canvas: x → horizontal, z → vertical
- Scale: `canvasWidth / arena_width`, maintain aspect ratio
- PyBullet note: terrain z maps to PyBullet Y, so `state.pos[1]` is the terrain z-axis

### 3. Integrate into SpectatorPage

**File:** `frontend/src/pages/SpectatorPage.jsx`

Insert `<ArenaView>` as the main visual element between `<MatchHeader>` and `<ScoreBar>`. Pass `rounds` (with `report_json` containing states) and agent name data.

---

## Files Summary

| File | Action | Lines |
|------|--------|-------|
| `core/environments/koth/env.py` | Edit `_build_round_report()` | ~10 |
| `frontend/src/components/ArenaView.jsx` | New file | ~200 |
| `frontend/src/pages/SpectatorPage.jsx` | Add `<ArenaView>` import + render | ~5 |

**No changes to:** `core/db.py`, `physics.py`, `supabase_schema.sql`, other frontend components

---

## Verification

```bash
# 1. Tests still pass (report structure change is additive)
.venv/bin/python -m pytest tests/ -v --tb=short -p no:langsmith

# 2. Frontend builds
cd frontend && npm run build

# 3. Run Phase 3 + open spectator URL
cd frontend && npm run dev  # Terminal 1
.venv/bin/python scripts/smoke_test.py --phase3  # Terminal 2

# Expected: 2D arena view with agents moving toward hill, playback controls
```

## Notes
- Agents are spheres (radius 0.4m) in the current physics — rendered as simple circles
- Default genomes have both agents walking toward the hill center (both have `hill_seek` behavior weight)
- With seed 42: arena preset is randomized, hill position varies, may have obstacles
- Smoke test runs 2 rounds × 3600 ticks = 720 state samples total — small enough for instant load
