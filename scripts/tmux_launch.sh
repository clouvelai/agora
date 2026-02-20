#!/usr/bin/env bash
# =============================================================================
# AGORA — Launch all workers in a tmux session
# Usage: bash scripts/tmux_launch.sh
#
# Creates a tmux session with:
#   - Window 0: Status dashboard (auto-refreshing)
#   - Window 1: Ralph loop orchestrator
#   - Windows 2-5: One worker per agent branch
#   - Window 6: Main repo shell (for manual git ops)
# =============================================================================
set -euo pipefail

SESSION="agora"

# Kill existing session if present
tmux kill-session -t "$SESSION" 2>/dev/null || true

# Create session (starts with window 0)
tmux new-session -d -s "$SESSION" -n "status" -x 220 -y 50

# ── Window 0: Status dashboard ────────────────────────────────────────────────
tmux send-keys -t "${SESSION}:0" "bash scripts/status.sh --watch" Enter

# ── Window 1: Orchestrator (ralph loop) ──────────────────────────────────────
tmux new-window -t "$SESSION" -n "ralph"
tmux send-keys -t "${SESSION}:1" "bash scripts/orchestrate.sh" Enter

# ── Windows 2-5: Workers ─────────────────────────────────────────────────────
WORKERS=("physics" "mcp-server" "orchestrator" "frontend")
WIN_NUM=2

for worker in "${WORKERS[@]}"; do
  tmux new-window -t "$SESSION" -n "$worker"
  tmux send-keys -t "${SESSION}:${WIN_NUM}" \
    "cd ../agora-${worker} && echo 'Worker: ${worker}' && echo 'Run: bash ../agora/scripts/launch_worker.sh ${worker}'" \
    Enter
  WIN_NUM=$((WIN_NUM + 1))
done

# ── Window 6: Main repo shell ─────────────────────────────────────────────────
tmux new-window -t "$SESSION" -n "main"
tmux send-keys -t "${SESSION}:6" "echo 'Main repo shell. git status:' && git status --short" Enter

# Focus on status window
tmux select-window -t "${SESSION}:0"

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  AGORA tmux session started: '$SESSION'"
echo ""
echo "  Attach:   tmux attach -t $SESSION"
echo "  Windows:"
echo "    0: status    — live build dashboard"
echo "    1: ralph     — orchestrator loop"
echo "    2: physics   — physics/genome worker"
echo "    3: mcp-server — MCP server worker"
echo "    4: orchestrator — match FSM worker"
echo "    5: frontend  — infra/frontend worker"
echo "    6: main      — manual git ops"
echo ""
echo "  To launch a worker in its window:"
echo "    Ctrl+b 2  (go to physics window)"
echo "    bash ../agora/scripts/launch_worker.sh physics"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

tmux attach -t "$SESSION"
