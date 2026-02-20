#!/usr/bin/env bash
# =============================================================================
# AGORA — Build Status Dashboard
# Usage: bash scripts/status.sh [--watch]
# =============================================================================

WATCH="${1:-}"
CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'

render() {
  clear
  echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  echo -e "${BOLD}  AGORA Build Status  $(date '+%H:%M:%S')${NC}"
  echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  echo ""

  # Task counts
  PENDING=$(ls .agora/tasks/pending/ 2>/dev/null | grep -c '\.md' || true)
  ACTIVE=$(ls .agora/tasks/active/ 2>/dev/null | grep -c '\.md' || true)
  REVIEW=$(ls .agora/tasks/review/ 2>/dev/null | grep -c '\.md' || true)
  DONE=$(ls .agora/tasks/done/ 2>/dev/null | grep -c '\.md' || true)

  echo -e "  📋 Pending:  ${YELLOW}${PENDING}${NC}   ⚡ Active: ${CYAN}${ACTIVE}${NC}   👀 Review: ${YELLOW}${REVIEW}${NC}   ✅ Done: ${GREEN}${DONE}${NC}"
  echo ""

  # Worktree status
  echo -e "${BOLD}  Worktrees${NC}"
  echo -e "  ─────────────────────────────────────────────────"
  for worktree in ../agora-*/; do
    [[ -d "$worktree" ]] || continue
    name=$(basename "$worktree")
    branch=$(git -C "$worktree" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
    commits=$(git -C "$worktree" rev-list --count HEAD ^main 2>/dev/null || echo "?")
    last=$(git -C "$worktree" log -1 --pretty=format:"%s" 2>/dev/null | head -c 50 || echo "—")
    task_file=$(ls "$worktree"*.current_task.md 2>/dev/null | head -1 || echo "")
    task_name=$(basename "$task_file" 2>/dev/null | sed 's/\.md//' || echo "idle")
    echo -e "  ${CYAN}${name}${NC}  [${branch}]  +${commits} commits"
    echo -e "    Task: ${task_name}"
    echo -e "    Last: ${last}"
    echo ""
  done

  # Active tasks
  if [[ $ACTIVE -gt 0 ]]; then
    echo -e "${BOLD}  Active Tasks${NC}"
    echo -e "  ─────────────────────────────────────────────────"
    for f in .agora/tasks/active/*.md; do
      [[ -f "$f" ]] || continue
      name=$(basename "$f" .md)
      branch=$(grep 'Branch:' "$f" | head -1 | sed 's/.*\*\*Branch:\*\* //' | xargs)
      echo -e "  ${YELLOW}▶${NC} ${name}  →  ${branch}"
    done
    echo ""
  fi

  # In review
  if [[ $REVIEW -gt 0 ]]; then
    echo -e "${BOLD}  Awaiting Review${NC}"
    echo -e "  ─────────────────────────────────────────────────"
    for f in .agora/tasks/review/*.md; do
      [[ -f "$f" ]] || continue
      echo -e "  ${YELLOW}👀${NC} $(basename "$f" .md)"
    done
    echo ""
  fi

  # Pending
  if [[ $PENDING -gt 0 ]]; then
    echo -e "${BOLD}  Pending Tasks${NC}"
    echo -e "  ─────────────────────────────────────────────────"
    for f in .agora/tasks/pending/*.md; do
      [[ -f "$f" ]] || continue
      branch=$(grep 'Branch:' "$f" | head -1 | sed 's/.*\*\*Branch:\*\* //' | xargs)
      echo -e "  ${NC}⏸  $(basename "$f" .md)  [${branch}]"
    done
    echo ""
  fi

  # Recent log tails
  echo -e "${BOLD}  Recent Activity (verify logs)${NC}"
  echo -e "  ─────────────────────────────────────────────────"
  for log in .agora/logs/verify-*.log; do
    [[ -f "$log" ]] || continue
    name=$(basename "$log" .log)
    last=$(tail -1 "$log" 2>/dev/null || echo "—")
    if echo "$last" | grep -qi "passed\|ok\|success"; then
      echo -e "  ${GREEN}✓${NC} ${name}: ${last}"
    elif echo "$last" | grep -qi "fail\|error"; then
      echo -e "  ${RED}✗${NC} ${name}: ${last}"
    else
      echo -e "  ${NC}  ${name}: ${last}"
    fi
  done

  echo ""
  echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  [[ "$WATCH" == "--watch" ]] && echo "  Refreshing every 10s... (Ctrl+C to stop)"
}

if [[ "$WATCH" == "--watch" ]]; then
  while true; do render; sleep 10; done
else
  render
fi
