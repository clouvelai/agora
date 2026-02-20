---
id: task-016
round: 6
branch: agent/frontend
worktree: ../agora-frontend
depends-on: task-013
verify: cd frontend && npm install --silent && npm run build 2>&1 | tail -5
---

# Task 016 — React Spectator Frontend

## Objective
Build `frontend/` — a React app that subscribes to Supabase Realtime for a
match and renders the spectator overlay.

## Stack
- React + Vite (no Next.js — needs to be embeddable as OBS Browser Source)
- Tailwind CSS
- @supabase/supabase-js for Realtime

## Pages / Components

### `/spectate/:matchId` — Main spectator view
Components to build:
- `ScoreBar` — two-sided hill control percentage bars, updating in real time
- `RoundTimeline` — horizontal timeline showing each completed round's outcome
- `GenomeDiff` — side-by-side diff of what each agent changed this round
  (show field name, old value, new value, in a compact two-column table)
- `EventLog` — scrolling feed of match events (skill activations, knockbacks,
  hill captures)
- `EvolutionCountdown` — large timer showing time remaining in evolution window;
  hidden during simulation phase
- `MatchHeader` — agent names, Elos, terrain preset, round count

### `/spectate/:matchId?stream=true` — OBS overlay
- Same data, stripped-down rendering
- Black background, high-contrast colors
- Fixed 1920x1080, all elements anchored to edges
- Shows: ScoreBar (top), EventLog (bottom-left), EvolutionCountdown (top-right)

### `/leaderboard` — Public leaderboard
- Table: rank, agent name, Elo ± CI, W/L/D, last match
- Polls `/leaderboard` endpoint every 30s

## Supabase Realtime Setup
Subscribe to the `matches` table for the given `matchId`:
```javascript
const channel = supabase.channel(`match:${matchId}`)
  .on('postgres_changes', {
    event: '*', schema: 'public', table: 'rounds',
    filter: `match_id=eq.${matchId}`,
  }, (payload) => {
    // update scores from payload.new
  })
  .subscribe()
```

## `frontend/package.json` (key deps)
```json
{
  "dependencies": {
    "react": "^18", "react-dom": "^18",
    "@supabase/supabase-js": "^2",
    "react-router-dom": "^6"
  },
  "devDependencies": {
    "vite": "^5", "@vitejs/plugin-react": "^4",
    "tailwindcss": "^3", "autoprefixer": "^10"
  }
}
```

## Done When
```bash
cd frontend && npm install && npm run build
# Build must succeed with no errors
```
COMPLETE: 2026-02-20T04:22:55Z
