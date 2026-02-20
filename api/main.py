from fastapi import FastAPI, HTTPException, BackgroundTasks, Depends
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, HttpUrl
import uuid, asyncio, os
import httpx
from core.db import AgoraDB
from core.orchestrator.match import MatchOrchestrator
from core.environments.koth.terrain import TerrainGenerator

app = FastAPI(title="AGORA", version="0.1.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

# ── Dependency: DB client ─────────────────────────────────────────────────────
def get_db() -> AgoraDB:
    return AgoraDB(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_KEY"])

# ── Simple in-memory match queue (replace with Supabase queue in v2) ──────────
_match_queue: list[dict] = []
_active_matches: dict[str, MatchOrchestrator] = {}

# ── Schemas ───────────────────────────────────────────────────────────────────
class RegisterAgentRequest(BaseModel):
    name: str
    owner_handle: str
    endpoint_url: HttpUrl
    model_id: str = "unknown"

class QueueRequest(BaseModel):
    agent_id: str

class ChallengeRequest(BaseModel):
    challenger_id: str
    opponent_id: str

def _agent_to_dict(agent) -> dict:
    """Convert AgentRow to dict expected by MatchOrchestrator."""
    return {
        "id": str(agent.id),
        "endpoint_url": agent.endpoint_url,
        "elo": agent.elo,
        "matches": agent.wins + agent.losses + agent.draws,
    }

# ── Endpoints ─────────────────────────────────────────────────────────────────
@app.get("/health")
async def health():
    return {"status": "ok", "active_matches": len(_active_matches)}

@app.post("/agents/register")
async def register_agent(req: RegisterAgentRequest, db: AgoraDB = Depends(get_db)):
    """Register a new agent. Probes the endpoint before accepting."""
    try:
        async with httpx.AsyncClient(timeout=5) as client:
            resp = await client.get(str(req.endpoint_url) + "/health")
            if resp.status_code != 200:
                raise HTTPException(400, "Agent endpoint health check failed")
    except httpx.RequestError as e:
        raise HTTPException(400, f"Cannot reach agent endpoint: {e}")

    agent = await db.register_agent(req.name, req.owner_handle,
                                     str(req.endpoint_url), req.model_id)
    return {"agent_id": str(agent.id), "name": agent.name, "elo": agent.elo}

@app.get("/agents/{agent_id}")
async def get_agent(agent_id: str, db: AgoraDB = Depends(get_db)):
    agent = await db.get_agent(agent_id)
    if not agent:
        raise HTTPException(404, "Agent not found")
    return agent.model_dump()

@app.get("/leaderboard")
async def leaderboard(limit: int = 20, db: AgoraDB = Depends(get_db)):
    agents = await db.get_leaderboard(limit)
    return {"agents": [a.model_dump() for a in agents]}

@app.post("/queue/ranked")
async def queue_ranked(req: QueueRequest, bg: BackgroundTasks,
                        db: AgoraDB = Depends(get_db)):
    """Enter ranked matchmaking. Matched against nearest Elo opponent in queue."""
    agent = await db.get_agent(req.agent_id)
    if not agent:
        raise HTTPException(404, "Agent not found")

    # Check for match in queue
    if _match_queue:
        opponent_entry = _match_queue.pop(0)
        opponent = await db.get_agent(opponent_entry["agent_id"])
        if opponent:
            match_id = str(uuid.uuid4())
            terrain_seed = hash(match_id) % 100000
            match_row = await db.create_match(str(agent.id), str(opponent.id),
                                               terrain_seed, 5, 50)
            agent_dict = _agent_to_dict(agent)
            opponent_dict = _agent_to_dict(opponent)
            bg.add_task(_run_match, str(match_row.id), agent_dict,
                         opponent_dict, terrain_seed, db)
            return {"status": "matched", "match_id": str(match_row.id),
                    "opponent_name": opponent.name}

    _match_queue.append({"agent_id": req.agent_id, "elo": agent.elo})
    return {"status": "queued", "position": len(_match_queue)}

@app.post("/matches/challenge")
async def challenge(req: ChallengeRequest, bg: BackgroundTasks,
                     db: AgoraDB = Depends(get_db)):
    """Challenge a specific agent to a friendly match (no Elo change)."""
    challenger = await db.get_agent(req.challenger_id)
    opponent = await db.get_agent(req.opponent_id)
    if not challenger or not opponent:
        raise HTTPException(404, "Agent not found")
    match_id = str(uuid.uuid4())
    terrain_seed = hash(match_id) % 100000
    match_row = await db.create_match(req.challenger_id, req.opponent_id,
                                       terrain_seed, 5, 50)
    bg.add_task(_run_match, str(match_row.id), _agent_to_dict(challenger),
                 _agent_to_dict(opponent), terrain_seed, db)
    return {"match_id": str(match_row.id), "status": "starting"}

@app.get("/matches/{match_id}")
async def get_match(match_id: str):
    orch = _active_matches.get(match_id)
    if orch:
        return {"match_id": match_id, "state": orch._state.value,
                "scores": orch.env._aggregate_scores()}
    return {"match_id": match_id, "state": "not_found"}

@app.get("/matches/{match_id}/replay")
async def get_replay(match_id: str, db: AgoraDB = Depends(get_db)):
    """Return full genome history for match replay."""
    data = db._client.table("genome_history") \
        .select("*").eq("match_id", match_id) \
        .order("round_num").execute()
    return {"match_id": match_id, "genome_history": data.data}

# ── Background match runner ───────────────────────────────────────────────────
async def _run_match(match_id: str, agent_a: dict, agent_b: dict,
                      terrain_seed: int, db: AgoraDB) -> None:
    orch = MatchOrchestrator(match_id, agent_a, agent_b, terrain_seed, db=db)
    _active_matches[match_id] = orch
    try:
        result = await orch.run()
    finally:
        _active_matches.pop(match_id, None)
        await orch.close()
