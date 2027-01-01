"""Exercise the Contexla HTTP endpoint with the official MCP Python SDK 2.4.1."""

import argparse
import asyncio
import json
import os
from pathlib import Path

from httpx2 import AsyncClient
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client


def lines(result):
    assert not result.is_error, "MCP tool returned an error"
    return dict(line.split("=", 1) for line in result.content[0].text.splitlines() if "=" in line)


async def request_approval(session, instance_id):
    result = await session.call_tool("integrity__demo_setup", {"instance_id": instance_id})
    assert not result.is_error
    assert result.structured_content["status"] == "pending_approval"
    request_id = result.structured_content["request_id"]
    status = lines(await session.call_tool("contexla__get_approval", {"request_id": request_id}))
    assert status["status"] == "pending" and "run_id" not in status
    return request_id


async def main(args):
    headers = {"Authorization": "Bearer " + os.environ["CONTEXLA_ACCEPTANCE_TOKEN"]}
    async with AsyncClient(headers=headers, trust_env=False) as http:
        async with streamable_http_client(args.url, http_client=http) as (read, write):
            async with ClientSession(read, write) as session:
                initialized = await session.initialize()
                assert initialized.protocol_version == "2025-11-25"
                tools = {tool.name: tool for tool in (await session.list_tools()).tools}

                if args.command == "request":
                    assert "integrity__demo_setup" in tools
                    assert "instance_id" in tools["integrity__demo_setup"].input_schema["required"]
                    approved = await request_approval(session, args.approve_instance)
                    rejected = await request_approval(session, args.reject_instance)
                    print(json.dumps({"approve": approved, "reject": rejected}))
                elif args.command == "verify":
                    approved = lines(await session.call_tool(
                        "contexla__get_approval", {"request_id": args.approved}
                    ))
                    rejected = lines(await session.call_tool(
                        "contexla__get_approval", {"request_id": args.rejected}
                    ))
                    assert approved["status"] == "approved" and "execution_note" not in approved
                    assert rejected["status"] == "rejected" and "run_id" not in rejected
                    run = lines(await session.call_tool(
                        "contexla__get_operation_run", {"run_id": approved["run_id"]}
                    ))
                    assert run["operation_id"] == "integrity.demo_setup"
                    assert run["status"] == "succeeded"
                    print(json.dumps({"run_id": run["id"], "status": run["status"], "rejected": True}))
                else:
                    fixtures = json.loads(args.fixtures.read_text(encoding="utf-8"))
                    for name, instance_id, expected in fixtures["reads"]:
                        assert "instance_id" in tools[name].input_schema["required"]
                        result = await session.call_tool(name, {"instance_id": instance_id})
                        assert not result.is_error, name
                        actual = json.loads(result.content[0].text.split("\n", 1)[1])
                        assert actual == expected, name
                    for name, arguments in fixtures["denials"]:
                        result = await session.call_tool(name, arguments)
                        assert result.is_error, name
                    print(f"Verified {len(fixtures['reads'])} MCP reads and "
                          f"{len(fixtures['denials'])} denied calls over HTTP.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", default="http://127.0.0.1:4117/api/mcp")
    commands = parser.add_subparsers(dest="command", required=True)
    request = commands.add_parser("request")
    request.add_argument("approve_instance")
    request.add_argument("reject_instance")
    verify = commands.add_parser("verify")
    verify.add_argument("approved")
    verify.add_argument("rejected")
    reads = commands.add_parser("reads")
    reads.add_argument("fixtures", type=Path)
    asyncio.run(main(parser.parse_args()))
