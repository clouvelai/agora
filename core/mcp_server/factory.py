from __future__ import annotations
from core.mcp_server.server import build_mcp_server


class MatchMCPSession:
    """Manages the two MCP server instances for one match."""

    def __init__(self, match_id: str, agent_a_id: str, agent_b_id: str,
                 terrain_seed: int, round_count: int = 5, ep_budget: int = 50):
        # Lazy import — KothEnv lives on the physics branch and may not be
        # present in every worktree.  Tests use MockEnvironment directly.
        from core.environments.koth.env import KothEnv

        self.match_id = match_id
        self.env = KothEnv(match_id, agent_a_id, agent_b_id,
                           terrain_seed, round_count, ep_budget)
        self.server_a = build_mcp_server(self.env, agent_a_id, match_id)
        self.server_b = build_mcp_server(self.env, agent_b_id, match_id)
        self.agent_a_id = agent_a_id
        self.agent_b_id = agent_b_id

    def get_server(self, agent_id: str):
        if agent_id == self.agent_a_id:
            return self.server_a
        if agent_id == self.agent_b_id:
            return self.server_b
        raise ValueError(f"Unknown agent: {agent_id}")
