"""실서버(E2E) 스모크: uvicorn(8900) + worker + PG(5434) + Redis(6381) 필요.

실행: E2E_ADMIN_EMAIL=<BOOTSTRAP_SYSADMIN_EMAILS 중 하나> E2E_ADMIN_PASSWORD=... uv run python tests/e2e_smoke.py
메신저는 승인 교인 전용이라, 관리자 계정으로 테스트 사용자를 승인한 뒤 진행한다.
pytest 대상이 아니라 운영 검증 스크립트다 (파일명이 test_*가 아닌 이유).
"""
import asyncio
import json
import os
import sys
import uuid

import httpx
import websockets

BASE = os.environ.get("E2E_BASE", "http://127.0.0.1:8900")
WS_BASE = BASE.replace("http", "ws")
ADMIN_EMAIL = os.environ.get("E2E_ADMIN_EMAIL", "")
ADMIN_PASSWORD = os.environ.get("E2E_ADMIN_PASSWORD", "")


async def admin_headers(client: httpx.AsyncClient) -> dict:
    r = await client.post(f"{BASE}/api/v1/auth/login", json={
        "email": ADMIN_EMAIL, "password": ADMIN_PASSWORD, "device": {"platform": "e2e"}})
    r.raise_for_status()
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


async def make_user(client: httpx.AsyncClient, nickname: str, admin: dict) -> dict:
    email = f"{nickname}-{uuid.uuid4().hex[:8]}@example.com"
    r = await client.post(f"{BASE}/api/v1/auth/register", json={
        "email": email, "password": "password123", "nickname": nickname})
    r.raise_for_status()
    bot_conv = r.json()["bot_conversation_id"]
    uid = r.json()["user"]["id"]
    r = await client.post(f"{BASE}/api/v1/members/signup-queue/{uid}/approve",
                          headers=admin, json={"name": nickname})
    r.raise_for_status()
    r = await client.post(f"{BASE}/api/v1/auth/login", json={
        "email": email, "password": "password123", "device": {"platform": "e2e"}})
    r.raise_for_status()
    d = r.json()
    return {"nickname": nickname, "token": d["access_token"], "user": d["user"],
            "bot_conv": bot_conv, "headers": {"Authorization": f"Bearer {d['access_token']}"}}


async def recv_until(ws, wanted: str, timeout: float = 10.0) -> dict:
    while True:
        evt = json.loads(await asyncio.wait_for(ws.recv(), timeout))
        if evt["type"] == wanted:
            return evt


async def main() -> None:
    ok = []
    async with httpx.AsyncClient(timeout=15) as client:
        admin = await admin_headers(client)
        a = await make_user(client, "에이", admin)
        b = await make_user(client, "비이", admin)

        # 잘못된 토큰은 4401
        try:
            async with websockets.connect(f"{WS_BASE}/ws?token=bad") as ws:
                await ws.recv()
            raise AssertionError("bad token accepted")
        except websockets.exceptions.ConnectionClosed as e:
            assert e.rcvd and e.rcvd.code == 4401, f"expected 4401, got {e.rcvd}"
        ok.append("4401 on bad token")

        r = await client.post(f"{BASE}/api/v1/conversations", headers=a["headers"],
                              json={"type": "dm", "member_ids": [b["user"]["id"]]})
        conv = r.json()["id"]

        async with websockets.connect(f"{WS_BASE}/ws?token={a['token']}") as wa, \
                   websockets.connect(f"{WS_BASE}/ws?token={b['token']}") as wb:
            # ping/pong heartbeat
            await wa.send(json.dumps({"type": "ping", "payload": {}}))
            await recv_until(wa, "pong")
            ok.append("ping/pong")

            # A→B 실시간 전달
            cmid = str(uuid.uuid4())
            await wa.send(json.dumps({"type": "message.send", "payload": {
                "client_msg_id": cmid, "conversation_id": conv,
                "content": {"type": "text", "text": "실시간 안녕"}}}))
            ack = await recv_until(wa, "message.ack")
            evt = await recv_until(wb, "message.new")
            assert evt["payload"]["message_id"] == ack["payload"]["message_id"]
            ok.append("realtime delivery A->B")

            # B 읽음 → A에게 read.update
            await wb.send(json.dumps({"type": "read.mark", "payload": {
                "conversation_id": conv,
                "last_read_message_id": ack["payload"]["message_id"]}}))
            await recv_until(wa, "read.update")
            ok.append("read receipt")

            # 봇 DM → 워커 자리표시 응답
            await wa.send(json.dumps({"type": "message.send", "payload": {
                "client_msg_id": str(uuid.uuid4()), "conversation_id": a["bot_conv"],
                "content": {"type": "text", "text": "봇 응답 테스트"}}}))
            evt = await recv_until(wa, "message.new", timeout=15)
            while evt["payload"]["sender"]["kind"] != "bot":
                evt = await recv_until(wa, "message.new", timeout=15)
            # 키 미설정이면 안내 메시지, 설정 시 실제 응답 — 둘 다 파이프라인 검증으로 충분
            assert evt["payload"]["content"].get("text") or evt["payload"]["content"].get("card")
            ok.append("bot pipeline (queue->worker->fanout)")

        # 재접속 갭 복구
        r = await client.post(f"{BASE}/api/v1/conversations/{conv}/messages", headers=a["headers"],
                              json={"client_msg_id": str(uuid.uuid4()),
                                    "content": {"type": "text", "text": "오프라인 중 메시지"}})
        offline_id = r.json()["message_id"]
        async with websockets.connect(f"{WS_BASE}/ws?token={b['token']}") as wb:
            await wb.send(json.dumps({"type": "sync.request",
                                      "payload": {"cursor": ack["payload"]["message_id"]}}))
            batch = await recv_until(wb, "sync.batch")
            ids = [e["payload"]["message_id"] for e in batch["payload"]["events"]]
            assert offline_id in ids
            ok.append("sync gap recovery")

    print("E2E PASS:", ", ".join(ok))


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except Exception as e:
        print("E2E FAIL:", repr(e))
        sys.exit(1)
