"""dialect 분기 벡터 컬럼 타입.

PG에서는 pgvector의 Vector(dim) 타입을, sqlite(테스트)에서는 단순 텍스트로 매핑한다.
이렇게 하면 sqlite에서 `Base.metadata.create_all`이 깨지지 않고(테스트는 임베딩을
실제로 쓰지 않음), pgvector 미설치 환경에서도 import가 안전하다.

핵심:
- pgvector가 설치돼 있고 dialect가 postgresql이면 Vector(dim)로 컴파일.
- 그 외(sqlite 등)에서는 길이 없는 텍스트로 저장(테스트에서는 항상 None).
"""
from __future__ import annotations

from sqlalchemy import Text
from sqlalchemy.types import TypeDecorator

try:  # pgvector는 PG 전용 — 미설치(테스트/경량 환경)면 None
    from pgvector.sqlalchemy import Vector as _PgVector
except Exception:  # pragma: no cover - 환경 의존
    _PgVector = None


class EmbeddingVector(TypeDecorator):
    """embedding 컬럼용 dialect 분기 타입.

    - postgresql + pgvector: Vector(dim) (코사인/거리 연산자 comparator 제공)
    - 그 외: Text (sqlite 테스트는 항상 NULL이라 직렬화 불필요)

    Comparator는 pgvector Vector의 것을 그대로 노출해 `col.cosine_distance(vec)` 등을
    PG에서 사용할 수 있게 한다(sqlite에선 호출하지 않음 — load_memories가 dialect 분기).
    """

    impl = Text
    cache_ok = True

    if _PgVector is not None:
        # pgvector의 비교 연산자(cosine_distance/l2_distance/max_inner_product)를 노출
        comparator_factory = _PgVector.Comparator

    def __init__(self, dim: int = 1024, *args, **kwargs):
        self.dim = dim
        super().__init__(*args, **kwargs)

    def load_dialect_impl(self, dialect):
        if dialect.name == "postgresql" and _PgVector is not None:
            return dialect.type_descriptor(_PgVector(self.dim))
        return dialect.type_descriptor(Text())


def pgvector_available() -> bool:
    return _PgVector is not None
