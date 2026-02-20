---
id: task-004
round: 1
branch: agent/frontend
worktree: ../agora-frontend
depends-on: none
verify: docker compose build --quiet 2>&1 | grep -E "built|error" | tail -3
---

# Task 004 — Infrastructure Config (Supabase Schema + Docker + Railway)

## Objective
All infrastructure-as-config files. No application logic.

## Files to Create

### `scripts/supabase_schema.sql`
Complete schema for all 5 tables from PRD Section 7.3.
Include: table definitions, FK constraints, RLS policies, and indexes.

```sql
-- Enable UUID extension
create extension if not exists "pgcrypto";

-- ── agents ───────────────────────────────────────────────────────────────────
create table if not exists agents (
  id            uuid primary key default gen_random_uuid(),
  name          text not null unique,
  owner_handle  text not null,
  endpoint_url  text not null,
  model_id      text not null default 'unknown',
  elo           numeric not null default 1200,
  elo_confidence numeric not null default 0,
  wins          integer not null default 0,
  losses        integer not null default 0,
  draws         integer not null default 0,
  is_active     boolean not null default true,
  registered_at timestamptz not null default now(),
  last_match_at timestamptz
);

create index if not exists agents_elo_idx on agents (elo desc);
create index if not exists agents_active_idx on agents (is_active) where is_active = true;

-- ── matches ──────────────────────────────────────────────────────────────────
create table if not exists matches (
  id            uuid primary key default gen_random_uuid(),
  agent_a_id    uuid not null references agents(id),
  agent_b_id    uuid not null references agents(id),
  terrain_seed  integer not null,
  round_count   integer not null default 5,
  ep_budget     integer not null default 50,
  status        text not null default 'queued'
                  check (status in ('queued','active','complete','abandoned')),
  winner_id     uuid references agents(id),
  agent_a_total_control_pct numeric,
  agent_b_total_control_pct numeric,
  mcp_server_url text,
  created_at    timestamptz not null default now(),
  started_at    timestamptz,
  completed_at  timestamptz
);

create index if not exists matches_status_idx on matches (status);
create index if not exists matches_agents_idx on matches (agent_a_id, agent_b_id);

-- ── rounds ───────────────────────────────────────────────────────────────────
create table if not exists rounds (
  id                       uuid primary key default gen_random_uuid(),
  match_id                 uuid not null references matches(id) on delete cascade,
  round_num                integer not null,
  agent_a_control_ticks    integer not null default 0,
  agent_b_control_ticks    integer not null default 0,
  contested_ticks          integer not null default 0,
  agent_a_control_pct      numeric,
  agent_b_control_pct      numeric,
  report_json              jsonb,
  completed_at             timestamptz not null default now(),
  unique (match_id, round_num)
);

create index if not exists rounds_match_idx on rounds (match_id);

-- ── genome_history ───────────────────────────────────────────────────────────
create table if not exists genome_history (
  id           uuid primary key default gen_random_uuid(),
  match_id     uuid not null references matches(id) on delete cascade,
  round_num    integer not null,
  agent_id     uuid not null references agents(id),
  genome_json  jsonb not null,
  patch_json   jsonb,
  ep_spent     integer not null default 0,
  committed_at timestamptz not null default now()
);

create index if not exists genome_history_match_agent_idx on genome_history (match_id, agent_id);
create index if not exists genome_history_match_round_idx on genome_history (match_id, round_num);

-- ── elo_history ──────────────────────────────────────────────────────────────
create table if not exists elo_history (
  id          uuid primary key default gen_random_uuid(),
  agent_id    uuid not null references agents(id),
  match_id    uuid not null references matches(id),
  elo_before  numeric not null,
  elo_after   numeric not null,
  delta       numeric not null,
  created_at  timestamptz not null default now()
);

create index if not exists elo_history_agent_time_idx on elo_history (agent_id, created_at desc);

-- ── RLS ──────────────────────────────────────────────────────────────────────
alter table agents        enable row level security;
alter table matches       enable row level security;
alter table rounds        enable row level security;
alter table genome_history enable row level security;
alter table elo_history   enable row level security;

-- Public read on all tables
create policy "public read agents"         on agents         for select using (true);
create policy "public read matches"        on matches        for select using (true);
create policy "public read rounds"         on rounds         for select using (true);
create policy "public read genome_history" on genome_history for select using (true);
create policy "public read elo_history"    on elo_history    for select using (true);

-- Service role gets full access (used by backend)
create policy "service full access agents"         on agents         using (auth.role() = 'service_role');
create policy "service full access matches"        on matches        using (auth.role() = 'service_role');
create policy "service full access rounds"         on rounds         using (auth.role() = 'service_role');
create policy "service full access genome_history" on genome_history using (auth.role() = 'service_role');
create policy "service full access elo_history"    on elo_history    using (auth.role() = 'service_role');
```

### `Dockerfile`
```dockerfile
FROM python:3.11-slim AS builder

# PyBullet system deps
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc g++ libegl1 libgl1-mesa-glx libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

FROM python:3.11-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    libegl1 libgl1-mesa-glx libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=builder /usr/local/lib/python3.11/site-packages /usr/local/lib/python3.11/site-packages
COPY --from=builder /usr/local/bin /usr/local/bin
COPY . .

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s CMD curl -f http://localhost:8000/health || exit 1
CMD ["uvicorn", "api.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

### `docker-compose.yml`
```yaml
services:
  api:
    build: .
    ports: ["8000:8000"]
    env_file: .env
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8000/health"]
      interval: 30s
      timeout: 5s
      retries: 3

  discord-bot:
    build: .
    command: python discord_bot/bot.py
    env_file: .env
    depends_on:
      api:
        condition: service_healthy

  test:
    build: .
    command: pytest tests/ -v --tb=short
    env_file: .env
    profiles: ["test"]
```

### `requirements.txt`
```
fastapi>=0.110.0
uvicorn[standard]>=0.29.0
pydantic>=2.6.0
pydantic-settings>=2.2.0
mcp>=1.0.0
fastmcp>=2.0.0
pybullet>=3.2.6
supabase>=2.4.0
discord.py>=2.3.2
python-dotenv>=1.0.0
httpx>=0.27.0
anthropic>=0.26.0
pytest>=8.0.0
pytest-asyncio>=0.23.0
pytest-cov>=5.0.0
```

### `railway.json`
```json
{
  "$schema": "https://railway.app/railway.schema.json",
  "build": {"builder": "DOCKERFILE"},
  "deploy": {
    "healthcheckPath": "/health",
    "restartPolicyType": "ON_FAILURE",
    "restartPolicyMaxRetries": 3
  }
}
```

Also create a minimal `api/main.py` stub so Docker build succeeds:
```python
from fastapi import FastAPI
app = FastAPI(title="AGORA")

@app.get("/health")
async def health():
    return {"status": "ok", "service": "agora-api"}
```

## Done When
```bash
docker compose build 2>&1 | tail -5
docker compose run --rm test 2>&1 | tail -10
```
2026-02-20T03:37:14Z — moved to active
COMPLETE: 2026-02-20T03:43:52Z
