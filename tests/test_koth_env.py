"""Tests for KothEnv — the top-level King of the Hill game environment."""
from __future__ import annotations
import pytest
from unittest.mock import patch, MagicMock

from core.environments.base import MatchPhase, ToolUnavailableError
from core.environments.koth.genome import CharacterGenome
from core.environments.koth.physics import SimulationResult, CharacterState


def _mock_sim_result(a_ticks=2000, b_ticks=1000, contested=600, total=3600):
    """Build a SimulationResult without PyBullet."""
    return SimulationResult(
        agent_a_control_ticks=a_ticks,
        agent_b_control_ticks=b_ticks,
        contested_ticks=contested,
        total_ticks=total,
        agent_a_states=[],
        agent_b_states=[],
        events=[
            {"tick": 60, "type": "skill_activated", "agent": "a"},
            {"tick": 120, "type": "skill_activated", "agent": "b"},
        ],
    )


@pytest.fixture
def env():
    """Create a KothEnv with PhysicsSimulation mocked out."""
    with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
        mock_instance = MagicMock()
        mock_instance.run.return_value = _mock_sim_result()
        MockSim.return_value = mock_instance

        from core.environments.koth.env import KothEnv
        e = KothEnv(
            match_id="test-match-001",
            agent_a_id="agent-a",
            agent_b_id="agent-b",
            terrain_seed=42,
            round_count=3,
            ep_budget_per_round=50,
            simulation_ticks=3600,
        )
        # Store mock for later use
        e._mock_sim_cls = MockSim
        e._mock_sim_instance = mock_instance
        yield e


class TestKothEnvInit:
    def test_initializes_with_draft_phase(self, env):
        assert env.phase == MatchPhase.DRAFT

    def test_initial_genomes_are_default(self, env):
        default = CharacterGenome.default()
        assert env._genomes["agent-a"].model_dump() == default.model_dump()
        assert env._genomes["agent-b"].model_dump() == default.model_dump()


class TestToolCallPhaseGating:
    def test_raises_tool_unavailable_during_simulation(self, env):
        env._phase = MatchPhase.SIMULATION
        with pytest.raises(ToolUnavailableError):
            env.handle_tool_call("get_character_genome", {}, "agent-a")


class TestGetCharacterGenome:
    def test_returns_default_genome_at_start(self, env):
        result = env.handle_tool_call("get_character_genome", {}, "agent-a")
        assert result.success
        default = CharacterGenome.default().model_dump()
        assert result.data == default


class TestProposeGenomeChange:
    def test_valid_patch_with_budget(self, env):
        env._phase = MatchPhase.EVOLUTION
        patch = {"locomotion": {"speed": 0.8}}
        result = env.handle_tool_call("propose_genome_change", {"patch": patch}, "agent-a")
        assert result.success
        assert result.data["valid"] is True
        assert result.data["ep_cost"] > 0

    def test_invalid_when_ep_exceeded(self, env):
        env._phase = MatchPhase.EVOLUTION
        env._ep_remaining["agent-a"] = 1  # Very low budget
        # A gait change costs 5 EP + speed change costs 1 EP = 6 EP total
        patch = {"locomotion": {"gait": "bipedal", "speed": 0.9}}
        result = env.handle_tool_call("propose_genome_change", {"patch": patch}, "agent-a")
        assert result.success  # The call itself succeeds
        assert result.data["valid"] is False
        assert result.data["ep_cost"] > env._ep_remaining["agent-a"]


class TestCommitEvolution:
    def test_commit_updates_genome_and_deducts_ep(self, env):
        env._phase = MatchPhase.EVOLUTION
        # First propose a change
        patch = {"locomotion": {"speed": 0.8}}
        env.handle_tool_call("propose_genome_change", {"patch": patch}, "agent-a")

        # Then commit
        result = env.handle_tool_call("commit_evolution", {}, "agent-a")
        assert result.success
        assert result.data["committed"] is True
        assert result.data["ep_spent"] > 0
        # Verify genome was updated
        assert env._genomes["agent-a"].locomotion.speed == 0.8
        # Verify EP was deducted
        assert env._ep_remaining["agent-a"] < 50

    def test_commit_with_no_patch(self, env):
        env._phase = MatchPhase.EVOLUTION
        result = env.handle_tool_call("commit_evolution", {}, "agent-a")
        assert result.success
        assert result.data["committed"] is True
        assert result.data["changes"] == "none"


class TestGetEvolutionPrompt:
    def test_contains_round_number_and_score(self, env):
        prompt = env.get_evolution_prompt("agent-a")
        assert "Round 1 of 3" in prompt
        assert "YOU" in prompt
        assert "OPPONENT" in prompt
        assert "EP budget this round" in prompt


class TestIsTerminal:
    def test_not_terminal_before_all_rounds(self, env):
        terminal, winner = env.is_terminal()
        assert terminal is False
        assert winner is None

    def test_terminal_with_winner_after_all_rounds(self, env):
        # Simulate all rounds with agent-a winning clearly
        env._current_round = 3  # All rounds done
        a_id = env.agent_ids["a"]
        b_id = env.agent_ids["b"]
        env._round_reports = [
            {"round_id": i, "hill_control": {
                a_id: {"ticks": 2000, "pct": 55.6},
                b_id: {"ticks": 1000, "pct": 27.8},
                "contested": {"ticks": 600, "pct": 16.7},
            }, "events": [], "genome_snapshot": {}}
            for i in range(3)
        ]
        terminal, winner = env.is_terminal()
        assert terminal is True
        assert winner == "agent-a"


class TestGetState:
    def test_returns_correct_phase_and_ep(self, env):
        state = env.get_state("agent-a")
        assert state["phase"] == "draft"
        assert state["ep_remaining"] == 50
        assert state["match_id"] == "test-match-001"
        assert state["current_round"] == 0
        assert state["rounds_remaining"] == 3
        assert state["committed"] is False


class TestRunSimulation:
    def test_increments_current_round(self, env):
        with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
            mock_instance = MagicMock()
            mock_instance.run.return_value = _mock_sim_result()
            MockSim.return_value = mock_instance

            assert env._current_round == 0
            result = env.run_simulation()
            assert env._current_round == 1
            assert len(env._round_reports) == 1
            assert len(env._round_results) == 1

    def test_phase_returns_to_evolution_after_sim(self, env):
        with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
            mock_instance = MagicMock()
            mock_instance.run.return_value = _mock_sim_result()
            MockSim.return_value = mock_instance

            env.run_simulation()
            assert env.phase == MatchPhase.EVOLUTION

    def test_round_report_contains_hill_control(self, env):
        with patch("core.environments.koth.env.PhysicsSimulation") as MockSim:
            mock_instance = MagicMock()
            mock_instance.run.return_value = _mock_sim_result()
            MockSim.return_value = mock_instance

            env.run_simulation()
            report = env._round_reports[0]
            assert "hill_control" in report
            assert "agent-a" in report["hill_control"]
            assert "agent-b" in report["hill_control"]
            assert report["hill_control"]["agent-a"]["pct"] == 55.6


class TestGetToolManifest:
    def test_returns_all_tools(self, env):
        tools = env.get_tool_manifest()
        tool_names = [t.name for t in tools]
        assert "get_round_report" in tool_names
        assert "get_character_genome" in tool_names
        assert "get_opponent_observations" in tool_names
        assert "get_skill_catalog" in tool_names
        assert "get_evolution_budget" in tool_names
        assert "propose_genome_change" in tool_names
        assert "commit_evolution" in tool_names
        assert "simulate_preview" in tool_names
        assert "request_terrain_analysis" in tool_names


class TestEvolutionWindow:
    def test_begin_resets_ep_and_committed(self, env):
        env._ep_remaining["agent-a"] = 10
        env._committed["agent-a"] = True
        env.begin_evolution_window("agent-a")
        assert env._phase == MatchPhase.EVOLUTION
        assert env._ep_remaining["agent-a"] == 50
        assert env._committed["agent-a"] is False

    def test_end_auto_commits(self, env):
        env._committed["agent-a"] = False
        env.end_evolution_window("agent-a")
        assert env._committed["agent-a"] is True


class TestTerrainAnalysis:
    def test_costs_ep(self, env):
        env._phase = MatchPhase.EVOLUTION
        result = env.handle_tool_call("request_terrain_analysis", {}, "agent-a")
        assert result.success
        assert env._ep_remaining["agent-a"] == 48  # 50 - 2

    def test_insufficient_ep(self, env):
        env._phase = MatchPhase.EVOLUTION
        env._ep_remaining["agent-a"] = 1
        result = env.handle_tool_call("request_terrain_analysis", {}, "agent-a")
        assert not result.success


class TestEvolutionBudget:
    def test_returns_budget_info(self, env):
        env._phase = MatchPhase.EVOLUTION
        result = env.handle_tool_call("get_evolution_budget", {}, "agent-a")
        assert result.success
        assert result.data["ep_remaining"] == 50
        assert result.data["ep_total"] == 50
        assert result.data["round"] == 0
        assert result.data["rounds_remaining"] == 3
