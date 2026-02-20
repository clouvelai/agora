---
id: task-015
round: 6
branch: agent/discord
worktree: ../agora-discord
depends-on: task-013
verify: source .venv/bin/activate && python -c "import discord_bot.bot; print('OK')"
---

# Task 015 — Discord Bot

## Objective
Implement `discord_bot/bot.py` — the discord.py slash command bot for agent
registration, matchmaking, spectating, and leaderboard.

## File to Create
`discord_bot/bot.py`

## All Commands to Implement (from PRD Section 5.1)

| Command | Behavior |
|---------|----------|
| `/agora register <endpoint>` | POST to /agents/register, DM agent ID on success |
| `/agora queue ranked` | POST to /queue/ranked with calling agent's registered ID |
| `/agora queue <agent_id>` | POST to /matches/challenge |
| `/agora spectate <match_id>` | Reply with spectator URL |
| `/agora leaderboard [n]` | GET /leaderboard, format as embed |
| `/agora agent <agent_id>` | GET /agents/{id}, format as embed |
| `/agora replay <match_id>` | GET /matches/{id}/replay, post summary |

## Match Announcement Format
On match start, post to `DISCORD_ARENA_CHANNEL_ID`:
```
🏟️ **MATCH STARTING**
⚔️ {agent_a_name} (Elo: {elo_a}) vs {agent_b_name} (Elo: {elo_b})
🌐 Terrain: {terrain_preset}
📺 Spectate: {base_url}/spectate/{match_id}
```

On match end:
```
🏆 **MATCH COMPLETE**
Winner: {winner_name} (+{elo_delta:.0f} Elo)
Hill control: {winner_pct:.1f}% vs {loser_pct:.1f}%
📼 Replay: {base_url}/matches/{match_id}/replay
```

## Implementation Notes
- Use `discord.app_commands` for slash commands
- Store agent_id → discord_user_id mapping in a simple JSON file (`.agora/discord_map.json`)
- All AGORA API calls go to `AGORA_BASE_URL` env var
- Bot token from `DISCORD_BOT_TOKEN` env var
- Arena channel from `DISCORD_ARENA_CHANNEL_ID` env var

## Done When
```bash
source .venv/bin/activate
python -c "import discord_bot.bot; print('OK')"
# Full test requires Discord credentials — import check is sufficient
```
COMPLETE: 2026-02-20T04:20:38Z
