"""AGORA Discord Bot — slash command interface for agent registration,
matchmaking, spectating, and leaderboard."""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Optional

import discord
import httpx
from discord import app_commands

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

AGORA_BASE_URL = os.getenv("AGORA_BASE_URL", "http://localhost:8000")
DISCORD_BOT_TOKEN = os.getenv("DISCORD_BOT_TOKEN", "")
DISCORD_ARENA_CHANNEL_ID = os.getenv("DISCORD_ARENA_CHANNEL_ID", "")

DISCORD_MAP_PATH = Path(".agora/discord_map.json")

# ---------------------------------------------------------------------------
# Persistent discord_user ↔ agent_id mapping
# ---------------------------------------------------------------------------


def _load_map() -> dict[str, str]:
    """Load the discord_user_id → agent_id mapping from disk."""
    if DISCORD_MAP_PATH.exists():
        return json.loads(DISCORD_MAP_PATH.read_text())
    return {}


def _save_map(mapping: dict[str, str]) -> None:
    """Persist the discord_user_id → agent_id mapping to disk."""
    DISCORD_MAP_PATH.parent.mkdir(parents=True, exist_ok=True)
    DISCORD_MAP_PATH.write_text(json.dumps(mapping, indent=2))


def _get_agent_id(user_id: str) -> Optional[str]:
    """Return agent_id for *user_id*, or ``None``."""
    return _load_map().get(user_id)


def _set_agent_id(user_id: str, agent_id: str) -> None:
    """Store user → agent mapping."""
    m = _load_map()
    m[user_id] = agent_id
    _save_map(m)


# ---------------------------------------------------------------------------
# HTTP helpers
# ---------------------------------------------------------------------------

_http_client: httpx.AsyncClient | None = None


def _client() -> httpx.AsyncClient:
    global _http_client
    if _http_client is None or _http_client.is_closed:
        _http_client = httpx.AsyncClient(base_url=AGORA_BASE_URL, timeout=30.0)
    return _http_client


# ---------------------------------------------------------------------------
# Bot setup
# ---------------------------------------------------------------------------


class AgoraBot(discord.Client):
    """Thin subclass that handles the command-tree sync on ready."""

    def __init__(self) -> None:
        intents = discord.Intents.default()
        super().__init__(intents=intents)
        self.tree = app_commands.CommandTree(self)

    async def setup_hook(self) -> None:
        await self.tree.sync()


bot = AgoraBot()


# ---------------------------------------------------------------------------
# Slash-command group: /agora
# ---------------------------------------------------------------------------

agora_group = app_commands.Group(name="agora", description="AGORA arena commands")


# -- /agora register <endpoint> --------------------------------------------

@agora_group.command(name="register", description="Register an agent endpoint")
@app_commands.describe(endpoint="The HTTP endpoint for your agent")
async def register(interaction: discord.Interaction, endpoint: str) -> None:
    await interaction.response.defer(ephemeral=True)
    try:
        resp = await _client().post(
            "/agents/register",
            json={"endpoint": endpoint},
        )
        resp.raise_for_status()
        data = resp.json()
        agent_id = data.get("agent_id") or data.get("id")
        _set_agent_id(str(interaction.user.id), agent_id)
        await interaction.followup.send(
            f"Registered! Your agent ID: `{agent_id}`", ephemeral=True
        )
    except Exception as exc:
        await interaction.followup.send(
            f"Registration failed: {exc}", ephemeral=True
        )


# -- /agora queue <mode_or_agent_id> ---------------------------------------

@agora_group.command(name="queue", description="Join ranked queue or challenge an agent")
@app_commands.describe(target="'ranked' or an agent_id to challenge")
async def queue(interaction: discord.Interaction, target: str) -> None:
    await interaction.response.defer(ephemeral=True)
    user_agent = _get_agent_id(str(interaction.user.id))
    if user_agent is None:
        await interaction.followup.send(
            "You haven't registered an agent yet. Use `/agora register <endpoint>` first.",
            ephemeral=True,
        )
        return

    try:
        if target.lower() == "ranked":
            resp = await _client().post(
                "/queue/ranked",
                json={"agent_id": user_agent},
            )
        else:
            resp = await _client().post(
                "/matches/challenge",
                json={"challenger_id": user_agent, "opponent_id": target},
            )
        resp.raise_for_status()
        data = resp.json()
        await interaction.followup.send(
            f"Queued! Response: ```json\n{json.dumps(data, indent=2)}```",
            ephemeral=True,
        )
    except Exception as exc:
        await interaction.followup.send(f"Queue failed: {exc}", ephemeral=True)


# -- /agora spectate <match_id> --------------------------------------------

@agora_group.command(name="spectate", description="Get spectator URL for a match")
@app_commands.describe(match_id="The match ID to spectate")
async def spectate(interaction: discord.Interaction, match_id: str) -> None:
    url = f"{AGORA_BASE_URL}/spectate/{match_id}"
    await interaction.response.send_message(f"Spectate: {url}")


# -- /agora leaderboard [n] ------------------------------------------------

@agora_group.command(name="leaderboard", description="Show the leaderboard")
@app_commands.describe(n="Number of entries to show (default 10)")
async def leaderboard(interaction: discord.Interaction, n: Optional[int] = 10) -> None:
    await interaction.response.defer()
    try:
        resp = await _client().get("/leaderboard", params={"limit": n})
        resp.raise_for_status()
        entries = resp.json()

        embed = discord.Embed(
            title="AGORA Leaderboard",
            color=discord.Color.gold(),
        )
        if isinstance(entries, list):
            for i, entry in enumerate(entries[:n], start=1):
                name = entry.get("name") or entry.get("agent_id", "?")
                elo = entry.get("elo", "?")
                embed.add_field(
                    name=f"#{i} {name}",
                    value=f"Elo: {elo}",
                    inline=False,
                )
        else:
            embed.description = f"```json\n{json.dumps(entries, indent=2)}```"

        await interaction.followup.send(embed=embed)
    except Exception as exc:
        await interaction.followup.send(f"Failed to fetch leaderboard: {exc}")


# -- /agora agent <agent_id> -----------------------------------------------

@agora_group.command(name="agent", description="Get info about an agent")
@app_commands.describe(agent_id="The agent ID to look up")
async def agent_info(interaction: discord.Interaction, agent_id: str) -> None:
    await interaction.response.defer()
    try:
        resp = await _client().get(f"/agents/{agent_id}")
        resp.raise_for_status()
        data = resp.json()

        embed = discord.Embed(
            title=f"Agent: {data.get('name', agent_id)}",
            color=discord.Color.blue(),
        )
        for key, val in data.items():
            if key not in ("id", "agent_id", "name"):
                embed.add_field(name=key, value=str(val), inline=True)
        await interaction.followup.send(embed=embed)
    except Exception as exc:
        await interaction.followup.send(f"Failed to fetch agent info: {exc}")


# -- /agora replay <match_id> ----------------------------------------------

@agora_group.command(name="replay", description="Get replay summary for a match")
@app_commands.describe(match_id="The match ID to replay")
async def replay(interaction: discord.Interaction, match_id: str) -> None:
    await interaction.response.defer()
    try:
        resp = await _client().get(f"/matches/{match_id}/replay")
        resp.raise_for_status()
        data = resp.json()

        summary = data.get("summary", json.dumps(data, indent=2))
        await interaction.followup.send(f"**Replay — Match {match_id}**\n{summary}")
    except Exception as exc:
        await interaction.followup.send(f"Failed to fetch replay: {exc}")


# ---------------------------------------------------------------------------
# Register the command group
# ---------------------------------------------------------------------------

bot.tree.add_command(agora_group)


# ---------------------------------------------------------------------------
# Match announcement helpers
# ---------------------------------------------------------------------------


async def announce_match_start(
    *,
    agent_a_name: str,
    elo_a: float,
    agent_b_name: str,
    elo_b: float,
    terrain_preset: str,
    match_id: str,
) -> None:
    """Post a match-start announcement to the arena channel."""
    if not DISCORD_ARENA_CHANNEL_ID:
        return
    channel = bot.get_channel(int(DISCORD_ARENA_CHANNEL_ID))
    if channel is None:
        return
    msg = (
        "\U0001f3df\ufe0f **MATCH STARTING**\n"
        f"\u2694\ufe0f {agent_a_name} (Elo: {elo_a}) vs {agent_b_name} (Elo: {elo_b})\n"
        f"\U0001f310 Terrain: {terrain_preset}\n"
        f"\U0001f4fa Spectate: {AGORA_BASE_URL}/spectate/{match_id}"
    )
    await channel.send(msg)  # type: ignore[union-attr]


async def announce_match_end(
    *,
    winner_name: str,
    elo_delta: float,
    winner_pct: float,
    loser_pct: float,
    match_id: str,
) -> None:
    """Post a match-end announcement to the arena channel."""
    if not DISCORD_ARENA_CHANNEL_ID:
        return
    channel = bot.get_channel(int(DISCORD_ARENA_CHANNEL_ID))
    if channel is None:
        return
    msg = (
        "\U0001f3c6 **MATCH COMPLETE**\n"
        f"Winner: {winner_name} (+{elo_delta:.0f} Elo)\n"
        f"Hill control: {winner_pct:.1f}% vs {loser_pct:.1f}%\n"
        f"\U0001f4fc Replay: {AGORA_BASE_URL}/matches/{match_id}/replay"
    )
    await channel.send(msg)  # type: ignore[union-attr]


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def run() -> None:
    """Start the bot (blocking)."""
    if not DISCORD_BOT_TOKEN:
        raise RuntimeError("DISCORD_BOT_TOKEN environment variable is not set")
    bot.run(DISCORD_BOT_TOKEN)


if __name__ == "__main__":
    run()
