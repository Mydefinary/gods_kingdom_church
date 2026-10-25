from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from app.api.deps import SessionDep, UserDep
from app.models import ConversationMember, Message, MessageFeedback

router = APIRouter(tags=["feedback"])


class FeedbackIn(BaseModel):
    rating: int = Field(description="1(도움됨) 또는 -1(별로)")
    comment: str | None = Field(default=None, max_length=500)


@router.post("/messages/{message_id}/feedback", status_code=201)
async def leave_feedback(message_id: str, body: FeedbackIn, session: SessionDep, user: UserDep):
    if body.rating not in (1, -1):
        raise HTTPException(status_code=422, detail="rating must be 1 or -1")
    msg = await session.get(Message, message_id)
    if msg is None:
        raise HTTPException(status_code=404)
    member = await session.get(ConversationMember, (msg.conversation_id, user.id))
    if member is None:
        raise HTTPException(status_code=403)

    existing = await session.get(MessageFeedback, (message_id, user.id))
    if existing is None:
        session.add(
            MessageFeedback(message_id=message_id, user_id=user.id,
                            rating=body.rating, comment=body.comment)
        )
    else:
        existing.rating = body.rating
        existing.comment = body.comment
    await session.commit()
    return {"ok": True}
