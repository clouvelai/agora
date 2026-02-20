"""Tests for the Elo / Bradley-Terry rating engine."""
from core.orchestrator.elo import (
    INITIAL_RATING,
    K_FACTOR_EARLY,
    K_FACTOR_NORMAL,
    EARLY_MATCH_THRESHOLD,
    expected_win_probability,
    calculate_update,
    outcome_from_control_pct,
)


class TestExpectedWinProbability:
    def test_equal_ratings_give_50_percent(self):
        prob = expected_win_probability(1200.0, 1200.0)
        assert prob == 0.5

    def test_higher_rated_has_greater_than_50_percent(self):
        prob = expected_win_probability(1400.0, 1200.0)
        assert prob > 0.5

    def test_lower_rated_has_less_than_50_percent(self):
        prob = expected_win_probability(1200.0, 1400.0)
        assert prob < 0.5

    def test_probabilities_sum_to_one(self):
        prob_a = expected_win_probability(1300.0, 1200.0)
        prob_b = expected_win_probability(1200.0, 1300.0)
        assert abs(prob_a + prob_b - 1.0) < 1e-9


class TestCalculateUpdate:
    def test_win_increases_winner_decreases_loser(self):
        result = calculate_update(1200.0, 1200.0, 1.0, 5, 5)
        assert result.agent_a_after > result.agent_a_before
        assert result.agent_b_after < result.agent_b_before

    def test_draw_moves_ratings_toward_each_other(self):
        result = calculate_update(1400.0, 1200.0, 0.5, 5, 5)
        # Higher-rated player loses a bit, lower-rated gains a bit
        assert result.agent_a_after < result.agent_a_before
        assert result.agent_b_after > result.agent_b_before

    def test_early_k_factor_produces_larger_updates(self):
        early = calculate_update(1200.0, 1200.0, 1.0, 5, 5)
        normal = calculate_update(1200.0, 1200.0, 1.0, 30, 30)
        assert abs(early.agent_a_delta) > abs(normal.agent_a_delta)

    def test_zero_sum_deltas(self):
        # When both players have the same K-factor, deltas should sum to ~0
        result = calculate_update(1200.0, 1200.0, 1.0, 5, 5)
        assert abs(result.agent_a_delta + result.agent_b_delta) < 0.1

    def test_zero_sum_deltas_normal_k(self):
        result = calculate_update(1300.0, 1200.0, 0.0, 30, 30)
        assert abs(result.agent_a_delta + result.agent_b_delta) < 0.1

    def test_before_values_match_inputs(self):
        result = calculate_update(1200.0, 1300.0, 1.0, 10, 10)
        assert result.agent_a_before == 1200.0
        assert result.agent_b_before == 1300.0

    def test_expected_a_win_populated(self):
        result = calculate_update(1200.0, 1200.0, 1.0, 5, 5)
        assert result.expected_a_win == 0.5


class TestOutcomeFromControlPct:
    def test_clear_win_for_a(self):
        assert outcome_from_control_pct(60.0, 40.0) == 1.0

    def test_clear_win_for_b(self):
        assert outcome_from_control_pct(40.0, 60.0) == 0.0

    def test_draw_within_1_percent(self):
        assert outcome_from_control_pct(50.4, 49.6) == 0.5

    def test_exact_tie(self):
        assert outcome_from_control_pct(50.0, 50.0) == 0.5

    def test_boundary_exactly_1_percent_is_not_draw(self):
        # Difference of exactly 1.0 is NOT < 1.0, so it's a win
        assert outcome_from_control_pct(50.5, 49.5) == 1.0

    def test_boundary_just_over(self):
        # Difference > 1.0 should produce a win
        assert outcome_from_control_pct(50.6, 49.5) == 1.0


class TestConstants:
    def test_initial_rating(self):
        assert INITIAL_RATING == 1200.0

    def test_k_factors(self):
        assert K_FACTOR_EARLY == 32.0
        assert K_FACTOR_NORMAL == 16.0

    def test_early_match_threshold(self):
        assert EARLY_MATCH_THRESHOLD == 20
