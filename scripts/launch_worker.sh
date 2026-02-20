#!/usr/bin/env bash
# =============================================================================
# AGORA — Launch a Claude Code worker in a specific worktree
# Usage: bash scripts/launch_worker.sh <branch-suffix> [task-file]
#
# Examples:
#   bash scripts/launch_worker.sh physics
#   bash scripts/launch_worker.sh mcp-server task-002-base-protocol.md
# =============================================================================
set -euo pipefail

BRANCH_SUFFIX="${1:-}"
TASK_FILE="${2:-}"

[[ -z "$BRANCH_SUFFIX" ]] && { echo "Usage: $0 <branch-suffix> [task-file]"; exit 1; }

# Map suffix to worktree dir and branch (handles mcp → agora-mcp / agent/mcp-server)
case "$BRANCH_SUFFIX" in
  mcp)    WORKTREE="../agora-mcp";           BRANCH="agent/mcp-server" ;;
  *)      WORKTREE="../agora-${BRANCH_SUFFIX}"; BRANCH="agent/${BRANCH_SUFFIX}" ;;
esac

[[ -d "$WORKTREE" ]] || { echo "Worktree not found: $WORKTREE — run setup.sh first"; exit 1; }

# If no task specified, pick the first pending task whose branch matches
if [[ -z "$TASK_FILE" ]]; then
  TASK_FILE=$(grep -rl "${BRANCH}" .agora/tasks/pending/ 2>/dev/null | head -1 || true)
  if [[ -z "$TASK_FILE" ]]; then
    echo "No pending tasks found for branch ${BRANCH}"
    echo "Available pending tasks:"
    ls .agora/tasks/pending/ 2>/dev/null || echo "  (none)"
    exit 1
  fi
fi

# Resolve to basename for pending dir
TASK_BASENAME="$(basename "$TASK_FILE")"
TASK_PATH=".agora/tasks/pending/${TASK_BASENAME}"

[[ -f "$TASK_PATH" ]] || { echo "Task not found: $TASK_PATH"; exit 1; }

# Copy task + build state into worktree
cp "$TASK_PATH" "${WORKTREE}/.current_task.md"
cp "AGORA_BUILD_STATE.md" "${WORKTREE}/AGORA_BUILD_STATE.md"
cp "AGORA_MVP_PRD.docx" "${WORKTREE}/AGORA_MVP_PRD.docx" 2>/dev/null || true

# Mark task as active
mv "$TASK_PATH" ".agora/tasks/active/${TASK_BASENAME}"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) — moved to active" >> ".agora/tasks/active/${TASK_BASENAME}"

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Launching worker: ${BRANCH}"
echo "  Worktree:         ${WORKTREE}"
echo "  Task:             ${TASK_BASENAME}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Build the prompt
WORKER_PROMPT=$(cat << PROMPT
You are a focused implementation agent working on the AGORA project.

## Your context
- Working branch: ${BRANCH}
- You are in worktree: ${WORKTREE}
- Main repo is at: $(pwd)
- Other agents are working in parallel on other branches — do NOT touch files outside your task scope

## Your task
$(cat "${WORKTREE}/.current_task.md")

## Instructions
1. Read AGORA_BUILD_STATE.md to understand what currently exists
2. Implement exactly what the task specifies — no more, no less
3. Write tests as specified in the "Done When" section
4. Run the verification commands yourself to confirm they pass
5. When complete:
   - Commit your changes: git add -A && git commit -m "feat: <task name>"
   - Copy your task file to the review directory in the MAIN repo:
     cp .current_task.md $(pwd)/.agora/tasks/review/${TASK_BASENAME}
   - Append "COMPLETE: $(date -u +%Y-%m-%dT%H:%M:%SZ)" to the copied file

## Hard constraints
- Stay within your task scope
- Do not modify pyproject.toml or Makefile unless you are task-003
- Do not install packages not in requirements — add to requirements.txt instead
- If you hit a blocker, write it to $(pwd)/.agora/logs/${BRANCH_SUFFIX}.log and stop
PROMPT
)

# Launch claude in the worktree
cd "${WORKTREE}"
echo "$WORKER_PROMPT" > .worker_prompt.md

echo "Starting Claude Code in ${WORKTREE}..."
echo "(Logs: $(pwd)/.worker.log)"
echo ""

# Unset CLAUDECODE to allow launching from within an existing Claude session
unset CLAUDECODE 2>/dev/null || true

claude --dangerously-skip-permissions \
  "$(cat .worker_prompt.md)" \
  2>&1 | tee ".worker.log" || true
