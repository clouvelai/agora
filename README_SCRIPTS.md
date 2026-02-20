# AGORA Scripts — Quick Reference

## First time setup
```bash
git clone <your-repo> agora && cd agora
cp /path/to/AGORA_MVP_PRD.docx .
bash setup.sh
```

## Daily workflow

### Option A: tmux (recommended — everything in one terminal)
```bash
bash scripts/tmux_launch.sh
# Then in each worker window:
bash ../agora/scripts/launch_worker.sh physics
bash ../agora/scripts/launch_worker.sh mcp-server
bash ../agora/scripts/launch_worker.sh orchestrator
bash ../agora/scripts/launch_worker.sh frontend
```

### Option B: separate terminals
```bash
# Terminal 1 — status
bash scripts/status.sh --watch

# Terminal 2 — orchestrator  
bash scripts/orchestrate.sh

# Terminal 3-6 — workers (one per branch)
bash scripts/launch_worker.sh physics
bash scripts/launch_worker.sh mcp-server
bash scripts/launch_worker.sh orchestrator
bash scripts/launch_worker.sh frontend
```

## Task flow
```
pending/ → (worker picks up) → active/ → (worker submits) → review/ → (ralph verifies) → done/
                                                                      ↘ (fail) → pending/ (annotated)
```

## Useful commands
```bash
# See current build state
bash scripts/status.sh

# Manually queue a new task
cp scripts/task_template.md .agora/tasks/pending/task-XXX-name.md

# Check verify logs
cat .agora/logs/verify-task-001-genome-schema.md.log

# Force-merge a branch manually (bypass ralph)
git merge --no-ff agent/physics -m "manual merge: physics done"

# Reset a worker's task back to pending
mv .agora/tasks/active/task-001-genome-schema.md .agora/tasks/pending/
```

## Script inventory
| Script | Purpose |
|--------|---------|
| `setup.sh` | One-time bootstrap: venv, dirs, worktrees, task files |
| `scripts/seed_tasks.sh` | Create Round 1 task files |
| `scripts/launch_worker.sh <branch>` | Start a Claude Code worker |
| `scripts/orchestrate.sh` | Ralph loop: review → verify → merge |
| `scripts/status.sh [--watch]` | Dashboard |
| `scripts/tmux_launch.sh` | Launch everything in tmux |
| `CLAUDE.md` | Auto-read by all Claude Code sessions |
