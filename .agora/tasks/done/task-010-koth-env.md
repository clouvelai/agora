---
id: task-010
round: 3
branch: agent/physics
worktree: ../agora-physics
depends-on: task-009
verify: source .venv/bin/activate && pytest tests/test_koth_env.py -v --tb=short
---

# Task 010 — KothEnv: Complete Game Environment

## Objective
Implement `core/environments/koth/env.py` — the `KothEnv` class that implements
`GameEnvironment` and orchestrates terrain, physics, skills, and round reporting.
This is the top-level game object that the MCP server will wrap.

## File to Create
`core/environments/koth/env.py`

## Implementation Spec

```python
from __future__ import annotations
import json
import uuid
from datetime import datetime
from core.environments.base import (
    GameEnvironment, MatchPhase, MCPTool, MCPToolResult,
    ToolUnavailableError, GenomeValidationError,
)
from core.environments.koth.genome import CharacterGenome, GenomeValidator, SKILL_CATALOG
from core.environments.koth.terrain import TerrainGenerator, ArenaLayout
from core.environments.koth.physics import PhysicsSimulation, SimulationResult
from core.environments.koth.skills import get_skill_catalog_summary

class KothEnv:
    """
    King of the Hill game environment.
    Implements the GameEnvironment protocol.
    One instance per match.
    """

    def __init__(
        self,
        match_id: str,
        agent_a_id: str,
        agent_b_id: str,
        terrain_seed: int,
        round_count: int = 5,
        ep_budget_per_round: int = 50,
        simulation_ticks: int = 3600,  # 60s at 60Hz
    ):
        self.match_id = match_id
        self.agent_ids = {"a": agent_a_id, "b": agent_b_id}
        self.terrain_seed = terrain_seed
        self.round_count = round_count
        self.ep_budget_per_round = ep_budget_per_round
        self.simulation_ticks = simulation_ticks

        # State
        self._phase = MatchPhase.DRAFT
        self._current_round = 0
        self._terrain: ArenaLayout = TerrainGenerator().generate(terrain_seed)
        self._genomes: dict[str, CharacterGenome] = {
            agent_a_id: CharacterGenome.default(),
            agent_b_id: CharacterGenome.default(),
        }
        self._pending_patches: dict[str, dict] = {agent_a_id: {}, agent_b_id: {}}
        self._ep_remaining: dict[str, int] = {agent_a_id: ep_budget_per_round,
                                               agent_b_id: ep_budget_per_round}
        self._committed: dict[str, bool] = {agent_a_id: False, agent_b_id: False}
        self._round_results: list[SimulationResult] = []
        self._round_reports: list[dict] = []
        self._evolution_start: datetime | None = None
        self._validator = GenomeValidator()

    @property
    def phase(self) -> MatchPhase:
        return self._phase

    # ── GameEnvironment Protocol ──────────────────────────────────────────────

    def get_tool_manifest(self) -> list[MCPTool]:
        return [
            MCPTool("get_round_report",
                "Get the structured performance report for a completed round.",
                {"type": "object", "properties": {"round_id": {"type": "integer", "description": "0-indexed round number. Use -1 for most recent."}}, "required": ["round_id"]}),
            MCPTool("get_character_genome",
                "Get your current character genome with all parameter values and valid ranges.",
                {"type": "object", "properties": {}}),
            MCPTool("get_opponent_observations",
                "Get observed behavioral patterns of your opponent (not their genome).",
                {"type": "object", "properties": {}}),
            MCPTool("get_skill_catalog",
                "Get all available skills with EP costs, cooldowns, and trigger conditions.",
                {"type": "object", "properties": {}}),
            MCPTool("get_evolution_budget",
                "Get remaining EP for this evolution window.",
                {"type": "object", "properties": {}}),
            MCPTool("propose_genome_change",
                "Propose a genome patch. Returns validation result and EP cost BEFORE committing.",
                {"type": "object", "properties": {"patch": {"type": "object", "description": "Partial genome dict to merge with current genome"}}, "required": ["patch"]}),
            MCPTool("commit_evolution",
                "Lock in all proposed changes. Must call before evolution window closes.",
                {"type": "object", "properties": {}}),
            MCPTool("simulate_preview",
                "Run a 10-second preview simulation with proposed changes. Costs 5 EP.",
                {"type": "object", "properties": {"patch": {"type": "object"}}, "required": ["patch"]}),
            MCPTool("request_terrain_analysis",
                "Get structured terrain analysis: hill slope, obstacles, approach vectors. Costs 2 EP.",
                {"type": "object", "properties": {}}),
        ]

    def handle_tool_call(self, tool_name: str, args: dict, agent_id: str) -> MCPToolResult:
        if self._phase == MatchPhase.SIMULATION:
            elapsed = (datetime.utcnow() - self._sim_start).total_seconds() if hasattr(self, '_sim_start') else 30
            raise ToolUnavailableError(tool_name, max(0, self.simulation_ticks/60 - elapsed))

        # Free tools
        if tool_name == "get_round_report":
            return self._handle_get_round_report(args, agent_id)
        if tool_name == "get_character_genome":
            return MCPToolResult.ok(self._genomes[agent_id].model_dump())
        if tool_name == "get_opponent_observations":
            return MCPToolResult.ok(self._build_opponent_observations(agent_id))
        if tool_name == "get_skill_catalog":
            return MCPToolResult.ok(get_skill_catalog_summary())
        if tool_name == "get_evolution_budget":
            return MCPToolResult.ok({
                "ep_remaining": self._ep_remaining[agent_id],
                "ep_total": self.ep_budget_per_round,
                "round": self._current_round,
                "rounds_remaining": self.round_count - self._current_round,
            })
        if tool_name == "propose_genome_change":
            return self._handle_propose_genome_change(args, agent_id)
        if tool_name == "commit_evolution":
            return self._handle_commit_evolution(agent_id)
        if tool_name == "simulate_preview":
            return self._handle_simulate_preview(args, agent_id)
        if tool_name == "request_terrain_analysis":
            return self._handle_terrain_analysis(agent_id)

        return MCPToolResult.error(f"Unknown tool: {tool_name}")

    def _handle_get_round_report(self, args: dict, agent_id: str) -> MCPToolResult:
        round_id = args.get("round_id", -1)
        if round_id == -1:
            round_id = len(self._round_reports) - 1
        if round_id < 0 or round_id >= len(self._round_reports):
            return MCPToolResult.error(f"No report for round {round_id}. Completed rounds: {len(self._round_reports)}")
        # Perspective: rename "my_agent" / "opponent" relative to caller
        report = self._round_reports[round_id].copy()
        return MCPToolResult.ok(self._perspective_report(report, agent_id))

    def _handle_propose_genome_change(self, args: dict, agent_id: str) -> MCPToolResult:
        patch = args.get("patch", {})
        result = self._validator.validate_patch(
            self._genomes[agent_id], patch, self._ep_remaining[agent_id]
        )
        if result.valid:
            self._pending_patches[agent_id] = patch
        return MCPToolResult.ok({
            "valid": result.valid,
            "errors": result.errors,
            "ep_cost": result.ep_cost,
            "ep_remaining_after": self._ep_remaining[agent_id] - result.ep_cost,
            "projected_genome": result.projected.model_dump() if result.projected else None,
        })

    def _handle_commit_evolution(self, agent_id: str) -> MCPToolResult:
        patch = self._pending_patches.get(agent_id, {})
        if not patch:
            self._committed[agent_id] = True
            return MCPToolResult.ok({"committed": True, "changes": "none"})
        result = self._validator.validate_patch(
            self._genomes[agent_id], patch, self._ep_remaining[agent_id]
        )
        if not result.valid:
            return MCPToolResult.error(f"Cannot commit invalid patch: {result.errors}")
        self._genomes[agent_id] = result.projected
        self._ep_remaining[agent_id] -= result.ep_cost
        self._committed[agent_id] = True
        self._pending_patches[agent_id] = {}
        return MCPToolResult.ok({"committed": True, "ep_spent": result.ep_cost,
                                  "ep_remaining": self._ep_remaining[agent_id]})

    def _handle_simulate_preview(self, args: dict, agent_id: str) -> MCPToolResult:
        if self._ep_remaining[agent_id] < 5:
            return MCPToolResult.error("Insufficient EP for preview (costs 5 EP)")
        patch = args.get("patch", {})
        result = self._validator.validate_patch(self._genomes[agent_id], patch, 999)
        if not result.valid:
            return MCPToolResult.error(f"Invalid patch: {result.errors}")
        # Run short preview sim (10s = 600 ticks)
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        preview = PhysicsSimulation(result.projected, self._genomes[opp_id], self._terrain)
        preview_result = preview.run(duration_ticks=600)
        self._ep_remaining[agent_id] -= 5
        total = preview_result.total_ticks or 1
        return MCPToolResult.ok({
            "preview_duration_s": 10,
            "ep_cost": 5,
            "estimated_hill_control_pct": round(preview_result.agent_a_control_ticks / total * 100, 1),
            "note": "10-second preview — not fully representative of 60-second match",
        })

    def _handle_terrain_analysis(self, agent_id: str) -> MCPToolResult:
        if self._ep_remaining[agent_id] < 2:
            return MCPToolResult.error("Insufficient EP for terrain analysis (costs 2 EP)")
        self._ep_remaining[agent_id] -= 2
        return MCPToolResult.ok(self._terrain.to_analysis_dict())

    def get_state(self, agent_id: str) -> dict:
        return {
            "match_id": self.match_id,
            "agent_id": agent_id,
            "phase": self._phase.value,
            "current_round": self._current_round,
            "rounds_remaining": self.round_count - self._current_round,
            "ep_remaining": self._ep_remaining.get(agent_id, 0),
            "committed": self._committed.get(agent_id, False),
            "scores": self._aggregate_scores(),
        }

    def get_resource(self, uri: str, agent_id: str) -> str:
        if uri == f"/match/{self.match_id}/state":
            return json.dumps(self.get_state(agent_id))
        if uri == f"/match/{self.match_id}/terrain":
            return json.dumps(self._terrain.to_analysis_dict())
        if uri == f"/agent/{agent_id}/history":
            return json.dumps({"rounds": len(self._round_reports),
                                "reports": self._round_reports})
        if uri == "/ruleset/current":
            return json.dumps({"ep_budget_per_round": self.ep_budget_per_round,
                                "round_count": self.round_count,
                                "simulation_duration_s": self.simulation_ticks / 60})
        return json.dumps({"error": f"Unknown resource: {uri}"})

    def tick(self, dt: float) -> None:
        pass  # Simulation runs synchronously via run_simulation()

    def is_terminal(self) -> tuple[bool, str | None]:
        if self._current_round < self.round_count:
            return (False, None)
        scores = self._aggregate_scores()
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        a_pct = scores.get(a_id, {}).get("total_control_pct", 0)
        b_pct = scores.get(b_id, {}).get("total_control_pct", 0)
        if abs(a_pct - b_pct) < 1.0:
            return (True, None)
        winner = a_id if a_pct > b_pct else b_id
        return (True, winner)

    def get_evolution_prompt(self, agent_id: str) -> str:
        scores = self._aggregate_scores()
        my_score = scores.get(agent_id, {}).get("total_control_pct", 0)
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        opp_score = scores.get(opp_id, {}).get("total_control_pct", 0)
        last_report = self._round_reports[-1] if self._round_reports else {}
        return (
            f"AGORA Evolution Window — Round {self._current_round + 1} of {self.round_count}\n\n"
            f"Cumulative hill control: YOU {my_score:.1f}% | OPPONENT {opp_score:.1f}%\n"
            f"EP budget this round: {self._ep_remaining[agent_id]}\n"
            f"Terrain: {self._terrain.preset.value}\n\n"
            f"Last round summary:\n{json.dumps(last_report, indent=2)[:1000]}\n\n"
            f"Your genome:\n{json.dumps(self._genomes[agent_id].model_dump(), indent=2)}\n\n"
            f"Use get_round_report(), get_opponent_observations(), propose_genome_change(), "
            f"and commit_evolution() to adapt your strategy."
        )

    def begin_evolution_window(self, agent_id: str) -> None:
        self._phase = MatchPhase.EVOLUTION
        self._ep_remaining[agent_id] = self.ep_budget_per_round
        self._committed[agent_id] = False
        self._pending_patches[agent_id] = {}
        self._evolution_start = datetime.utcnow()

    def end_evolution_window(self, agent_id: str) -> None:
        if not self._committed[agent_id]:
            # Auto-commit: keep current genome unchanged
            self._committed[agent_id] = True

    # ── Simulation runner (called by match orchestrator) ──────────────────────
    def run_simulation(self) -> SimulationResult:
        """Run one round of physics simulation. Called between evolution windows."""
        self._phase = MatchPhase.SIMULATION
        self._sim_start = datetime.utcnow()
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        sim = PhysicsSimulation(self._genomes[a_id], self._genomes[b_id], self._terrain)
        result = sim.run(duration_ticks=self.simulation_ticks)
        self._round_results.append(result)
        report = self._build_round_report(result, self._current_round, a_id, b_id)
        self._round_reports.append(report)
        self._current_round += 1
        self._phase = MatchPhase.EVOLUTION
        return result

    # ── Private helpers ───────────────────────────────────────────────────────
    def _build_round_report(self, result: SimulationResult, round_num: int,
                             a_id: str, b_id: str) -> dict:
        total = result.total_ticks or 1
        return {
            "round_id": round_num,
            "duration_ticks": result.total_ticks,
            "hill_control": {
                a_id: {"ticks": result.agent_a_control_ticks,
                        "pct": round(result.agent_a_control_ticks / total * 100, 1)},
                b_id: {"ticks": result.agent_b_control_ticks,
                        "pct": round(result.agent_b_control_ticks / total * 100, 1)},
                "contested": {"ticks": result.contested_ticks,
                               "pct": round(result.contested_ticks / total * 100, 1)},
            },
            "events": result.events,
            "genome_snapshot": {
                a_id: self._genomes[a_id].model_dump(),
                b_id: self._genomes[b_id].model_dump(),
            },
        }

    def _perspective_report(self, report: dict, agent_id: str) -> dict:
        """Rename agent keys to my_agent/opponent from caller's perspective."""
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        hc = report.get("hill_control", {})
        return {
            **report,
            "hill_control": {
                "my_agent": hc.get(agent_id, {}),
                "opponent": hc.get(opp_id, {}),
                "contested": hc.get("contested", {}),
            },
        }

    def _build_opponent_observations(self, agent_id: str) -> dict:
        """Infer opponent behavior from round history (not genome — agents must infer)."""
        if not self._round_reports:
            return {"note": "No rounds completed yet"}
        opp_id = [k for k in self.agent_ids.values() if k != agent_id][0]
        control_trend = [
            r["hill_control"].get(opp_id, {}).get("pct", 0)
            for r in self._round_reports
        ]
        return {
            "rounds_observed": len(self._round_reports),
            "opponent_control_trend": control_trend,
            "avg_opponent_control_pct": sum(control_trend) / len(control_trend) if control_trend else 0,
            "opponent_skill_activations": sum(
                1 for r in self._round_reports
                for e in r.get("events", [])
                if e.get("agent") == opp_id and e.get("type") == "skill_activated"
            ),
            "notes": "Genome details not observable — infer strategy from behavior patterns",
        }

    def _aggregate_scores(self) -> dict:
        a_id = self.agent_ids["a"]
        b_id = self.agent_ids["b"]
        if not self._round_reports:
            return {a_id: {"total_control_pct": 0, "rounds_won": 0},
                    b_id: {"total_control_pct": 0, "rounds_won": 0}}
        a_pcts = [r["hill_control"].get(a_id, {}).get("pct", 0) for r in self._round_reports]
        b_pcts = [r["hill_control"].get(b_id, {}).get("pct", 0) for r in self._round_reports]
        return {
            a_id: {"total_control_pct": round(sum(a_pcts) / len(a_pcts), 1),
                    "rounds_won": sum(1 for a, b in zip(a_pcts, b_pcts) if a > b + 1)},
            b_id: {"total_control_pct": round(sum(b_pcts) / len(b_pcts), 1),
                    "rounds_won": sum(1 for a, b in zip(a_pcts, b_pcts) if b > a + 1)},
        }
```

## Test File
`tests/test_koth_env.py` — mock PhysicsSimulation to avoid PyBullet in unit tests.
Cover:
- KothEnv initializes with MatchPhase.DRAFT
- handle_tool_call raises ToolUnavailableError during SIMULATION phase
- get_character_genome returns CharacterGenome.default() at start
- propose_genome_change returns valid=True for valid patch with budget
- propose_genome_change returns valid=False when EP exceeded
- commit_evolution updates genome and deducts EP
- get_evolution_prompt contains round number and score
- is_terminal returns False before all rounds complete
- is_terminal returns (True, winner_id) after all rounds with clear winner
- get_state returns correct phase and ep_remaining
- run_simulation (mocked) increments current_round

## Done When
```bash
source .venv/bin/activate && pytest tests/test_koth_env.py -v --tb=short
```
COMPLETE: 2026-02-20T03:55:10Z
