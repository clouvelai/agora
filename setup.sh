#!/usr/bin/env bash
# =============================================================================
# AGORA — Repository Bootstrap
# Run once after cloning: bash setup.sh
# =============================================================================
set -euo pipefail

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'

info()    { echo -e "${CYAN}[setup]${NC} $*"; }
success() { echo -e "${GREEN}[ok]${NC} $*"; }
warn()    { echo -e "${YELLOW}[warn]${NC} $*"; }
die()     { echo -e "${RED}[error]${NC} $*"; exit 1; }

# ── 1. Verify we're in the repo root ─────────────────────────────────────────
[[ -f "AGORA_MVP_PRD.docx" ]] || die "Run this from the repo root (AGORA_MVP_PRD.docx not found)"

# ── 2. Python env ─────────────────────────────────────────────────────────────
info "Creating Python virtual environment..."
python3 -m venv .venv
source .venv/bin/activate
pip install --quiet --upgrade pip

info "Installing Python dependencies..."
pip install --quiet \
  fastapi uvicorn[standard] \
  pydantic pydantic-settings \
  mcp fastmcp \
  pybullet \
  supabase \
  discord.py \
  python-dotenv \
  httpx \
  pytest pytest-asyncio pytest-cov \
  anthropic

success "Python env ready (.venv)"

# ── 3. Node (for docx tooling only) ──────────────────────────────────────────
if command -v node &>/dev/null; then
  info "Installing Node deps..."
  npm install --silent docx 2>/dev/null || warn "npm install skipped (non-critical)"
fi

# ── 4. Directory structure ────────────────────────────────────────────────────
info "Creating project structure..."
mkdir -p \
  core/environments/koth \
  core/environments/negotiation \
  core/mcp_server \
  core/orchestrator \
  api \
  discord_bot \
  frontend/src \
  reference_agent \
  scripts \
  tests \
  .agora/tasks/pending \
  .agora/tasks/active \
  .agora/tasks/done \
  .agora/tasks/review \
  .agora/logs

# Touch __init__.py files
for dir in core core/environments core/environments/koth core/environments/negotiation \
           core/mcp_server core/orchestrator api discord_bot reference_agent tests; do
  touch "$dir/__init__.py"
done

success "Directory structure created"

# ── 5. .env template ─────────────────────────────────────────────────────────
if [[ ! -f .env ]]; then
  cat > .env << 'EOF'
# Supabase
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_ANON_KEY=your-anon-key
SUPABASE_SERVICE_KEY=your-service-key

# Anthropic (for reference agent)
ANTHROPIC_API_KEY=your-key

# Discord
DISCORD_BOT_TOKEN=your-token
DISCORD_GUILD_ID=your-guild-id
DISCORD_ARENA_CHANNEL_ID=your-channel-id

# App
AGORA_ENV=development
AGORA_BASE_URL=http://localhost:8000
MATCH_EP_BUDGET_PER_ROUND=50
MATCH_DEFAULT_ROUNDS=5
EVOLUTION_WINDOW_SECONDS=120
SIMULATION_DURATION_SECONDS=60
EOF
  success ".env template created (fill in values)"
else
  warn ".env already exists, skipping"
fi

# ── 6. Git worktrees for parallel agents ─────────────────────────────────────
info "Setting up git worktrees for parallel development..."

BRANCHES=(
  "agent/physics:../agora-physics"
  "agent/mcp-server:../agora-mcp"
  "agent/orchestrator:../agora-orchestrator"
  "agent/frontend:../agora-frontend"
  "agent/discord:../agora-discord"
)

for entry in "${BRANCHES[@]}"; do
  branch="${entry%%:*}"
  path="${entry##*:}"
  if [[ ! -d "$path" ]]; then
    git worktree add "$path" -b "$branch" 2>/dev/null && success "Worktree: $path ($branch)"
  else
    warn "Worktree already exists: $path"
  fi
done

# ── 7. Seed BUILD_STATE.md ────────────────────────────────────────────────────
cat > AGORA_BUILD_STATE.md << 'EOF'
# AGORA Build State
> Updated by orchestrator after each merge. Workers read this before starting.

## Status: BOOTSTRAPPED — Phase 1 starting

## What Exists and Passes Tests
- [ ] Nothing yet

## Active Branches
| Branch | Worker | Task | Status |
|--------|--------|------|--------|
| agent/physics | unassigned | — | idle |
| agent/mcp-server | unassigned | — | idle |
| agent/orchestrator | unassigned | — | idle |
| agent/frontend | unassigned | — | idle |
| agent/discord | unassigned | — | idle |

## Merged to Main
(none yet)

## Known Blockers
(none)
EOF

success "AGORA_BUILD_STATE.md initialized"

# ── 8. Seed initial task files ────────────────────────────────────────────────
info "Seeding Round 1 task files..."
bash scripts/seed_tasks.sh

# ── 9. Supabase schema ───────────────────────────────────────────────────────
info "Supabase schema at: scripts/supabase_schema.sql"
info "Run it in your Supabase SQL editor to initialize tables"

echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  AGORA bootstrap complete.${NC}"
echo ""
echo -e "  Next steps:"
echo -e "  1. Fill in ${YELLOW}.env${NC}"
echo -e "  2. Run Supabase schema: ${CYAN}scripts/supabase_schema.sql${NC}"
echo -e "  3. Launch orchestrator: ${CYAN}bash scripts/orchestrate.sh${NC}"
echo -e "  4. Launch workers:      ${CYAN}bash scripts/launch_worker.sh <branch>${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
