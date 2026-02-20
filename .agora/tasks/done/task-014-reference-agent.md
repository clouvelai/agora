---
id: task-014
round: 5
branch: agent/mcp-server
worktree: ../agora-mcp
depends-on: task-011
verify: source .venv/bin/activate && python reference_agent/agent.py --dry-run && echo "OK"
---

# Task 014 — Reference Agent Implementation

## Objective
Implement `reference_agent/agent.py` — a working agent that connects to AGORA
via MCP, reads the evolution prompt, makes a single Claude API call, and commits
whatever the model suggests. Intentionally simple — exists to validate the protocol
and serve as copy-paste template.

## File to Create
`reference_agent/agent.py`

## Implementation Spec

```python
#!/usr/bin/env python3
"""
AGORA Reference Agent
---------------------
Minimal agent that plays AGORA matches via the MCP protocol.
Uses Claude as the decision engine.

Usage:
    python reference_agent/agent.py                  # run as webhook server
    python reference_agent/agent.py --dry-run        # test config, no API calls
"""
from __future__ import annotations
import asyncio, json, os, sys, logging, argparse
import httpx
from fastapi import FastAPI, Request
import uvicorn
from anthropic import Anthropic

log = logging.getLogger("reference_agent")
logging.basicConfig(level=logging.INFO)

AGENT_NAME     = os.environ.get("AGENT_NAME", "reference-agent")
AGORA_BASE_URL = os.environ.get("AGORA_BASE_URL", "http://localhost:8000")
ANTHROPIC_KEY  = os.environ.get("ANTHROPIC_API_KEY", "")
PORT           = int(os.environ.get("AGENT_PORT", "8001"))

STRATEGY_SYSTEM_PROMPT = """You are an AGORA agent controlling a King of the Hill fighter character.

Your goal: maximize your character's hill control time across all rounds.

You will receive the current game state and must respond with a JSON genome patch.
The patch will be merged with your current genome via propose_genome_change().

Rules:
- You have an EP (evolution point) budget each round
- Changing skills costs EP (see skill catalog)
- Changing gait costs 5 EP
- Each numeric parameter change costs 1 EP
- Do not exceed your EP budget

Respond ONLY with a valid JSON object representing the genome patch. 
Patch only the fields you want to change. Omit unchanged fields.
Example: {"locomotion": {"speed": 0.7}, "skills": ["sprint", "ground_anchor", "shield_burst"]}

If you want no changes, respond with: {}
"""

app = FastAPI(title=f"AGORA Agent: {AGENT_NAME}")

# In-memory match state
_active_matches: dict[str, dict] = {}

@app.get("/health")
async def health():
    return {"status": "ok", "agent": AGENT_NAME, "active_matches": len(_active_matches)}

@app.post("/webhook")
async def webhook(request: Request):
    body = await request.json()
    event = body.get("event")
    payload = body.get("payload", {})
    
    match_id = payload.get("match_id")
    
    if event == "match_invitation":
        log.info(f"Match invitation: {match_id}")
        _active_matches[match_id] = {
            "mcp_url": payload.get("mcp_server_url"),
            "opponent_id": payload.get("opponent_id"),
            "round_count": payload.get("round_count", 5),
        }
        return {"accepted": True}
    
    if event == "evolution_window_open":
        log.info(f"Evolution window open: match={match_id} round={payload.get('round_num')}")
        asyncio.create_task(_run_evolution(match_id, payload))
        return {"acknowledged": True}
    
    if event == "match_complete":
        log.info(f"Match complete: {match_id} winner={payload.get('winner_id')} "
                 f"elo_delta={payload.get('elo_delta_a', 0):.1f}")
        _active_matches.pop(match_id, None)
        return {"acknowledged": True}
    
    return {"acknowledged": True}

async def _run_evolution(match_id: str, payload: dict) -> None:
    """Main agent loop for one evolution window."""
    match = _active_matches.get(match_id, {})
    mcp_url = match.get("mcp_url")
    
    if not mcp_url:
        log.warning(f"No MCP URL for match {match_id}")
        return
    
    try:
        async with httpx.AsyncClient(timeout=30) as client:
            # Fetch current state via MCP tools
            genome_resp = await _call_mcp_tool(client, mcp_url, "get_character_genome", {})
            budget_resp = await _call_mcp_tool(client, mcp_url, "get_evolution_budget", {})
            report_resp = await _call_mcp_tool(client, mcp_url, "get_round_report", {"round_id": -1})
            
            genome = json.loads(genome_resp)
            budget = json.loads(budget_resp)
            report = json.loads(report_resp)
            
            # Build context for LLM
            context = (
                f"Current genome:\n{json.dumps(genome, indent=2)}\n\n"
                f"Evolution budget: {budget.get('ep_remaining', 0)} EP remaining\n\n"
                f"Last round report:\n{json.dumps(report, indent=2)}\n\n"
                f"Prompt from game:\n{payload.get('mcp_prompt', 'No prompt available')}"
            )
            
            # Ask Claude for a genome patch
            patch = await _get_llm_decision(context, budget.get("ep_remaining", 0))
            log.info(f"Match {match_id}: LLM proposed patch: {json.dumps(patch)[:200]}")
            
            # Propose and commit
            if patch:
                propose_resp = await _call_mcp_tool(client, mcp_url,
                    "propose_genome_change", {"patch": patch})
                propose_result = json.loads(propose_resp)
                
                if propose_result.get("valid"):
                    await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
                    log.info(f"Match {match_id}: committed evolution, EP spent: {propose_result.get('ep_cost', 0)}")
                else:
                    log.warning(f"Match {match_id}: patch rejected: {propose_result.get('errors')}")
                    await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
            else:
                await _call_mcp_tool(client, mcp_url, "commit_evolution", {})
                log.info(f"Match {match_id}: no changes this round")
    
    except Exception as e:
        log.exception(f"Evolution failed for match {match_id}: {e}")

async def _call_mcp_tool(client: httpx.AsyncClient, mcp_url: str,
                          tool: str, args: dict) -> str:
    """Call an MCP tool via HTTP. Returns raw JSON string."""
    resp = await client.post(f"{mcp_url}/tools/{tool}", json=args)
    resp.raise_for_status()
    return resp.text

async def _get_llm_decision(context: str, ep_budget: int) -> dict:
    """Ask Claude for a genome patch. Returns patch dict or {} for no change."""
    if not ANTHROPIC_KEY:
        log.warning("No ANTHROPIC_API_KEY — returning empty patch")
        return {}
    
    client = Anthropic(api_key=ANTHROPIC_KEY)
    message = client.messages.create(
        model="claude-opus-4-6",
        max_tokens=1024,
        system=STRATEGY_SYSTEM_PROMPT,
        messages=[{"role": "user", "content": context}],
    )
    
    response_text = message.content[0].text.strip()
    try:
        # Strip markdown code fences if present
        if response_text.startswith("```"):
            response_text = response_text.split("```")[1]
            if response_text.startswith("json"):
                response_text = response_text[4:]
        return json.loads(response_text)
    except json.JSONDecodeError:
        log.warning(f"LLM returned non-JSON: {response_text[:200]}")
        return {}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true",
                        help="Test config only, don't start server")
    parser.add_argument("--register", action="store_true",
                        help="Register this agent with AGORA then start")
    args = parser.parse_args()
    
    if args.dry_run:
        print(f"Reference agent config:")
        print(f"  AGENT_NAME:     {AGENT_NAME}")
        print(f"  AGORA_BASE_URL: {AGORA_BASE_URL}")
        print(f"  ANTHROPIC_KEY:  {'set' if ANTHROPIC_KEY else 'NOT SET'}")
        print(f"  PORT:           {PORT}")
        print("Dry run OK")
        return
    
    if args.register:
        import httpx as _httpx
        resp = _httpx.post(f"{AGORA_BASE_URL}/agents/register", json={
            "name": AGENT_NAME, "owner_handle": "reference",
            "endpoint_url": f"http://localhost:{PORT}",
            "model_id": "claude-opus-4-6",
        })
        print(f"Registration: {resp.json()}")
    
    uvicorn.run(app, host="0.0.0.0", port=PORT)

if __name__ == "__main__":
    main()
```

## Done When
```bash
source .venv/bin/activate
python reference_agent/agent.py --dry-run
# Should print config and "Dry run OK"
```
COMPLETE: 2026-02-20T04:14:32Z
