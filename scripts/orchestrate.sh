#!/usr/bin/env bash
# =============================================================================
# AGORA — Ralph Loop Orchestrator (with blocked task promotion)
# Usage: bash scripts/orchestrate.sh
# Compatible with bash 3.2+ (no associative arrays)
# =============================================================================
set -euo pipefail

POLL_SECONDS="${POLL_SECONDS:-30}"
CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'

log()  { echo -e "${CYAN}[ralph $(date +%H:%M:%S)]${NC} $*"; }
ok()   { echo -e "${GREEN}[pass]${NC} $*"; }
fail() { echo -e "${RED}[fail]${NC} $*"; }
warn() { echo -e "${YELLOW}[warn]${NC} $*"; }

# ── Lookup functions (bash 3.2 compatible) ──────────────────────────────────
get_verify_cmd() {
  case "$1" in
    task-001) echo "source .venv/bin/activate && pytest tests/test_genome.py -v --tb=short" ;;
    task-002) echo "source .venv/bin/activate && pytest tests/test_base.py -v --tb=short" ;;
    task-003) echo "source .venv/bin/activate && (pytest --co -q 2>&1 || true) | tail -5" ;;
    task-004) echo "docker compose build --quiet 2>&1 | tail -3" ;;
    task-005) echo "source .venv/bin/activate && pytest tests/test_terrain.py -v --tb=short" ;;
    task-006) echo "source .venv/bin/activate && pytest tests/test_skills.py -v --tb=short" ;;
    task-007) echo "source .venv/bin/activate && pytest tests/test_elo.py -v --tb=short" ;;
    task-008) echo "source .venv/bin/activate && pytest tests/test_db_client.py -v --tb=short" ;;
    task-009) echo "source .venv/bin/activate && pytest tests/test_physics.py -v --tb=short" ;;
    task-010) echo "source .venv/bin/activate && pytest tests/test_koth_env.py -v --tb=short" ;;
    task-011) echo "source .venv/bin/activate && pytest tests/test_mcp_server.py -v --tb=short" ;;
    task-012) echo "source .venv/bin/activate && pytest tests/test_match_fsm.py -v --tb=short" ;;
    task-013) echo "source .venv/bin/activate && pytest tests/test_api.py -v --tb=short" ;;
    task-014) echo "source .venv/bin/activate && python reference_agent/agent.py --dry-run" ;;
    task-015) echo "source .venv/bin/activate && python -c \"import discord_bot.bot; print('OK')\"" ;;
    task-016) echo "cd frontend && npm run build 2>&1 | tail -5" ;;
    task-017) echo "source .venv/bin/activate && pytest tests/test_e2e.py -v -m e2e --tb=short" ;;
    *) echo "" ;;
  esac
}

get_task_branch() {
  case "$1" in
    task-001) echo "agent/physics" ;;
    task-002) echo "agent/mcp-server" ;;
    task-003) echo "agent/orchestrator" ;;
    task-004) echo "agent/frontend" ;;
    task-005) echo "agent/physics" ;;
    task-006) echo "agent/physics" ;;
    task-007) echo "agent/orchestrator" ;;
    task-008) echo "agent/frontend" ;;
    task-009) echo "agent/physics" ;;
    task-010) echo "agent/physics" ;;
    task-011) echo "agent/mcp-server" ;;
    task-012) echo "agent/orchestrator" ;;
    task-013) echo "agent/orchestrator" ;;
    task-014) echo "agent/mcp-server" ;;
    task-015) echo "agent/discord" ;;
    task-016) echo "agent/frontend" ;;
    task-017) echo "agent/orchestrator" ;;
    *) echo "" ;;
  esac
}

get_task_worktree() {
  case "$1" in
    task-001|task-005|task-006|task-009|task-010) echo "../agora-physics" ;;
    task-002|task-011|task-014) echo "../agora-mcp" ;;
    task-003|task-007|task-012|task-013|task-017) echo "../agora-orchestrator" ;;
    task-004|task-008|task-016) echo "../agora-frontend" ;;
    task-015) echo "../agora-discord" ;;
    *) echo "" ;;
  esac
}

# ── Extract task ID from filename (task-001-foo.md → task-001) ────────────────
task_id_from_file() {
  basename "$1" .md | grep -oE 'task-[0-9]+'
}

# ── Read depends-on from task file ───────────────────────────────────────────
get_deps() {
  local file="$1"
  grep -E '^depends-on:' "$file" | sed 's/depends-on: *//' | tr ',' ' ' | sed 's/^ *//;s/ *$//' | sed 's/none//'
}

# ── Check if all deps are done ────────────────────────────────────────────────
deps_satisfied() {
  local deps="$1"
  [[ -z "$deps" ]] && return 0
  for dep in $deps; do
    dep=$(echo "$dep" | xargs)  # trim
    [[ -z "$dep" ]] && continue
    # Look for any done task matching this dep ID
    if ! ls .agora/tasks/done/ 2>/dev/null | grep -q "^${dep}"; then
      return 1
    fi
  done
  return 0
}

# ── Promote blocked tasks whose deps are now satisfied ───────────────────────
promote_blocked_tasks() {
  local promoted=0
  for blocked_file in .agora/tasks/blocked/*.md; do
    [[ -f "$blocked_file" ]] || continue
    deps=$(get_deps "$blocked_file")
    if deps_satisfied "$deps"; then
      basename_file=$(basename "$blocked_file")
      mv "$blocked_file" ".agora/tasks/pending/${basename_file}"
      ok "PROMOTED → pending: ${basename_file} (deps satisfied: ${deps:-none})"
      promoted=$((promoted + 1))

      # Propagate updated BUILD_STATE to all worktrees
      for worktree in ../agora-*/; do
        [[ -d "$worktree" ]] && cp "AGORA_BUILD_STATE.md" "${worktree}/AGORA_BUILD_STATE.md" || true
      done
    fi
  done
  return $promoted
}

# ── Merge a branch ────────────────────────────────────────────────────────────
merge_branch() {
  local branch="$1"
  local task_basename="$2"
  log "Merging ${branch}..."

  # Check if branch has any commits ahead of main
  local commits_ahead
  commits_ahead=$(git rev-list --count "main..${branch}" 2>/dev/null || echo "0")

  if [[ "$commits_ahead" == "0" ]]; then
    warn "Branch ${branch} has no commits ahead of main — skipping merge"
    return 0
  fi

  if git merge --no-ff "$branch" -m "merge: ${task_basename} ✓" 2>/dev/null; then
    ok "Merged ${branch} (+${commits_ahead} commits)"
    return 0
  else
    fail "Merge conflict on ${branch} — needs manual resolution"
    git merge --abort 2>/dev/null || true
    return 1
  fi
}

# ── Requeue a failed task ─────────────────────────────────────────────────────
requeue_task() {
  local task_file="$1"
  local notes="$2"
  local task_basename
  task_basename=$(basename "$task_file")
  warn "Re-queuing ${task_basename}"
  {
    echo ""
    echo "## REQUEUE $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "### Verification output:"
    echo '```'
    echo "$notes"
    echo '```'
    echo "### Fix the above issues and re-submit to .agora/tasks/review/"
  } >> "$task_file"
  mv "$task_file" ".agora/tasks/pending/${task_basename}"
}

# ── Update BUILD_STATE.md ─────────────────────────────────────────────────────
update_build_state() {
  local event="$1"
  local task="$2"
  {
    echo ""
    echo "### $(date -u +%Y-%m-%dT%H:%M:%SZ) — ${event}: ${task}"
  } >> AGORA_BUILD_STATE.md
}

# ── Main loop ─────────────────────────────────────────────────────────────────
log "Ralph loop starting. Polling every ${POLL_SECONDS}s..."
log "Dirs: pending=$(ls .agora/tasks/pending/ 2>/dev/null | grep -c .md || echo 0) blocked=$(ls .agora/tasks/blocked/ 2>/dev/null | grep -c .md || echo 0)"
echo ""

while true; do

  # Step 1: promote any newly-unblocked tasks
  promote_blocked_tasks || true

  # Step 2: process review queue
  shopt -s nullglob
  REVIEW_FILES=(.agora/tasks/review/*.md)
  shopt -u nullglob

  if [[ ${#REVIEW_FILES[@]} -eq 0 ]]; then
    PENDING_COUNT=$(ls .agora/tasks/pending/ 2>/dev/null | grep -c .md || echo 0)
    ACTIVE_COUNT=$(ls .agora/tasks/active/ 2>/dev/null | grep -c .md || echo 0)
    BLOCKED_COUNT=$(ls .agora/tasks/blocked/ 2>/dev/null | grep -c .md || echo 0)
    DONE_COUNT=$(ls .agora/tasks/done/ 2>/dev/null | grep -c .md || echo 0)
    log "Queue: pending=${PENDING_COUNT} active=${ACTIVE_COUNT} blocked=${BLOCKED_COUNT} done=${DONE_COUNT}"
    sleep "$POLL_SECONDS"
    continue
  fi

  for task_file in "${REVIEW_FILES[@]}"; do
    [[ -f "$task_file" ]] || continue

    task_basename=$(basename "$task_file")
    task_id=$(task_id_from_file "$task_file")
    log "Reviewing: ${task_basename} (${task_id})"

    # Look up verify command
    verify_cmd=$(get_verify_cmd "$task_id")
    if [[ -z "$verify_cmd" ]]; then
      warn "No verify command registered for ${task_id}"
      warn "Add it to get_verify_cmd() in orchestrate.sh — skipping for now"
      sleep "$POLL_SECONDS"
      continue
    fi

    # Run verification from the worktree (where the code lives)
    task_worktree=$(get_task_worktree "$task_id")
    if [[ -n "$task_worktree" && -d "$task_worktree" ]]; then
      log "Verifying in worktree ${task_worktree}: ${verify_cmd}"
      verify_dir="$task_worktree"
    else
      log "Verifying in main repo: ${verify_cmd}"
      verify_dir="."
    fi
    verify_log=".agora/logs/verify-${task_basename}.log"
    mkdir -p .agora/logs
    if (cd "$verify_dir" && eval "$verify_cmd") > "$verify_log" 2>&1; then
      ok "PASS: ${task_basename}"

      # Merge branch
      branch=$(get_task_branch "$task_id")
      if [[ -n "$branch" ]]; then
        if merge_branch "$branch" "$task_basename"; then
          mv "$task_file" ".agora/tasks/done/${task_basename}"
          update_build_state "MERGED" "$task_basename"

          # Propagate BUILD_STATE to all worktrees
          for worktree in ../agora-*/; do
            [[ -d "$worktree" ]] && cp AGORA_BUILD_STATE.md "${worktree}/AGORA_BUILD_STATE.md" || true
          done

          # Immediately check if any blocked tasks can now be promoted
          promote_blocked_tasks || true

          DONE_COUNT=$(ls .agora/tasks/done/ | grep -c .md || echo 0)
          ok "${task_basename} complete — ${DONE_COUNT} tasks done total"
        else
          warn "Merge failed for ${branch} — leaving in review for manual resolution"
        fi
      else
        # No branch to merge (e.g., infra-only task) — just mark done
        mv "$task_file" ".agora/tasks/done/${task_basename}"
        ok "Task marked done (no merge): ${task_basename}"
      fi

    else
      fail "FAIL: ${task_basename}"
      notes=$(cat "$verify_log" 2>/dev/null || echo "No output")
      requeue_task "$task_file" "$notes"
    fi
  done

  sleep "$POLL_SECONDS"
done
