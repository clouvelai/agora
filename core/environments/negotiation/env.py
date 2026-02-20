"""Stub NegotiationEnv — satisfies GameEnvironment protocol with minimal implementations."""
from __future__ import annotations

from core.environments.base import MCPTool, MCPToolResult


class NegotiationEnv:
    """Placeholder negotiation environment for future implementation."""

    def __init__(self, match_id: str, agent_a_id: str, agent_b_id: str):
        self.match_id = match_id
        self.agent_a_id = agent_a_id
        self.agent_b_id = agent_b_id

    def get_tool_manifest(self) -> list[MCPTool]:
        return []

    def handle_tool_call(self, tool_name: str, args: dict, agent_id: str) -> MCPToolResult:
        return MCPToolResult.error(f"NegotiationEnv not yet implemented: {tool_name}")

    def get_state(self, agent_id: str) -> dict:
        return {"match_id": self.match_id, "phase": "stub"}

    def get_resource(self, uri: str, agent_id: str) -> str:
        return '{"error": "not implemented"}'

    def tick(self, dt: float) -> None:
        pass

    def is_terminal(self) -> tuple[bool, str | None]:
        return (False, None)
