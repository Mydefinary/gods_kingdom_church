"""WS 이벤트 프로토콜 — docs/protocol.md 가 단일 진실, 이 모듈은 그 구현."""
import datetime as dt
from typing import Any

from pydantic import BaseModel, Field

from app.models import Message, User, new_ulid


def envelope(type_: str, conversation_id: str | None, payload: dict[str, Any]) -> dict[str, Any]:
    return {
        "v": 1,
        "type": type_,
        "event_id": f"evt_{new_ulid()}",
        "conversation_id": conversation_id,
        "ts": dt.datetime.now(dt.timezone.utc).isoformat(),
        "payload": payload,
    }


def message_payload(
    msg: Message,
    sender: User,
    *,
    reactions: list[dict[str, Any]] | None = None,
    reply_preview: dict[str, Any] | None = None,
) -> dict[str, Any]:
    deleted = msg.deleted_at is not None
    return {
        "edited": msg.edited_at is not None,
        "message_id": msg.id,
        # 보낸 사람의 낙관적(optimistic) 버블과 매칭/중복제거하는 데 사용. 없으면 null.
        "client_msg_id": msg.client_msg_id,
        "conversation_id": msg.conversation_id,
        "sender": {
            "id": sender.id,
            "kind": "bot" if sender.is_bot else "user",
            "nickname": sender.nickname,
        },
        # 삭제된 메시지는 원문 노출 금지 — 플레이스홀더로 대체.
        "content": {"type": "deleted"} if deleted else msg.content,
        "deleted": deleted,
        "reply_to": msg.reply_to,
        # [{"emoji": str, "user_ids": [str, ...]}]
        "reactions": reactions or [],
        # {"nickname": str, "text": str} 또는 None
        "reply_preview": reply_preview,
        "created_at": msg.created_at.isoformat() if msg.created_at else None,
    }


# ---------- 클라이언트 → 서버 페이로드 ----------

# BL-65: 메시지 텍스트 상한(단일 출처). WS/REST 입력 검증 + 서비스 방어 이중화가 공유.
# 수 MB 텍스트가 DB·팬아웃·LLM 컨텍스트로 흐르는 것을 막는다.
MAX_MESSAGE_TEXT = 8000


class MessageContent(BaseModel):
    type: str = "text"  # text | image | link
    text: str | None = Field(default=None, max_length=MAX_MESSAGE_TEXT)
    attachment_id: str | None = None
    action_id: str | None = None


class MessageSendPayload(BaseModel):
    client_msg_id: str = Field(min_length=1, max_length=36)
    conversation_id: str
    content: MessageContent
    reply_to: str | None = None
    action_id: str | None = None


class ReadMarkPayload(BaseModel):
    conversation_id: str
    last_read_message_id: str


class TypingPayload(BaseModel):
    conversation_id: str


class SyncRequestPayload(BaseModel):
    cursor: str | None = None


class ClientEvent(BaseModel):
    type: str
    payload: dict[str, Any] = Field(default_factory=dict)
