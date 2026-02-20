from __future__ import annotations
import json
from fastmcp import FastMCP
from core.environments.base import GameEnvironment, ToolUnavailableError


def _create_tool_handler(tool_name: str, schema: dict, env: GameEnvironment, agent_id: str):
    """
    Dynamically create an async handler function with a proper typed signature
    derived from the tool's JSON Schema. FastMCP v3 does not support **kwargs,
    so we must generate real parameter signatures.
    """
    props = schema.get("properties", {})
    required = set(schema.get("required", []))

    type_map = {
        "string": "str",
        "integer": "int",
        "number": "float",
        "boolean": "bool",
        "object": "dict",
        "array": "list",
    }

    params_required: list[str] = []
    params_optional: list[str] = []
    param_names: list[str] = []
    for pname, pdef in props.items():
        ptype = type_map.get(pdef.get("type", "string"), "str")
        param_names.append(pname)
        if pname in required:
            params_required.append(f"{pname}: {ptype}")
        else:
            params_optional.append(f"{pname}: {ptype} = None")

    all_params = ", ".join(params_required + params_optional)
    kwargs_dict = ", ".join(f'"{n}": {n}' for n in param_names) if param_names else ""

    func_code = f"""
async def {tool_name}({all_params}) -> str:
    return _dispatch({{{kwargs_dict}}})
"""

    def _dispatch(kwargs: dict) -> str:
        try:
            result = env.handle_tool_call(tool_name, kwargs)
            if result.is_error:
                return json.dumps({"error": result.error_msg})
            return json.dumps(result.content)
        except ToolUnavailableError as e:
            return json.dumps({
                "error": "tools_unavailable_during_simulation",
                "tool": e.tool_name,
                "available_in_seconds": e.available_in_seconds,
            })
        except Exception as e:
            return json.dumps({"error": str(e)})

    namespace: dict = {"_dispatch": _dispatch}
    exec(func_code, namespace)  # noqa: S102
    return namespace[tool_name]


def build_mcp_server(env: GameEnvironment, agent_id: str, match_id: str) -> FastMCP:
    """
    Build a FastMCP server for one agent's view of one match.
    Each agent gets their own server instance (different perspective on state).
    """
    mcp = FastMCP(f"agora-match-{match_id}-{agent_id}")

    # ── Dynamically register tools from env manifest ──────────────────────────
    for tool_def in env.get_tool_manifest():
        handler = _create_tool_handler(
            tool_def.name, tool_def.input_schema, env, agent_id
        )
        mcp.tool(name=tool_def.name, description=tool_def.description)(handler)

    # ── Resources ─────────────────────────────────────────────────────────────
    @mcp.resource(f"resource://match/{match_id}/state")
    async def match_state() -> str:
        return env.get_resource(f"/match/{match_id}/state", agent_id)

    @mcp.resource(f"resource://match/{match_id}/terrain")
    async def match_terrain() -> str:
        return env.get_resource(f"/match/{match_id}/terrain", agent_id)

    @mcp.resource(f"resource://agent/{agent_id}/history")
    async def agent_history() -> str:
        return env.get_resource(f"/agent/{agent_id}/history", agent_id)

    @mcp.resource("resource://ruleset/current")
    async def ruleset() -> str:
        return env.get_resource("/ruleset/current", agent_id)

    # ── Prompt ────────────────────────────────────────────────────────────────
    @mcp.prompt("strategic_briefing")
    async def strategic_briefing() -> str:
        return env.get_evolution_prompt(agent_id)

    return mcp
