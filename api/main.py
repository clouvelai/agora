from fastapi import FastAPI
app = FastAPI(title="AGORA")

@app.get("/health")
async def health():
    return {"status": "ok", "service": "agora-api"}
