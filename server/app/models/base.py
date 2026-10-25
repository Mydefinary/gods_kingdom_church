"""SQLAlchemy 선언 베이스와 공용 헬퍼.

`app.models`(코어 테이블)와 `app.modules.*.models`(교회 도메인 모듈)가 같은 Base·메타데이터를
공유하도록 분리했다. 모듈 모델은 순환 import를 피하려고 `app.models`가 아니라 이 파일을 import한다.
"""
import datetime as dt

from sqlalchemy import MetaData
from sqlalchemy.orm import DeclarativeBase
from ulid import ULID


def new_ulid() -> str:
    return str(ULID())


def utcnow() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


class Base(DeclarativeBase):
    metadata = MetaData(
        naming_convention={
            "ix": "ix_%(column_0_label)s",
            "uq": "uq_%(table_name)s_%(column_0_name)s",
            "fk": "fk_%(table_name)s_%(column_0_name)s_%(referred_table_name)s",
            "pk": "pk_%(table_name)s",
        }
    )
