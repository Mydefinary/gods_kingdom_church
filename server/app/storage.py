"""파일 저장 추상화 — 로컬 디스크 / S3 호환(Cloudflare R2·AWS S3·NCP 등).

백엔드는 설정(`storage_backend`)으로 선택한다. 기본값 "local"이라 기존 동작 무영향.
S3 백엔드는 egress 무료인 R2를 1차 타깃으로 하며, boto3는 지연 임포트라
로컬만 쓰면 boto3 미설치여도 동작한다.
"""
import os
from pathlib import Path
from typing import Protocol

from app.config import Settings
from app.models import new_ulid


class StorageBackend(Protocol):
    def save(self, data: bytes, ext: str) -> str: ...
    def read(self, path: str) -> bytes: ...
    def delete(self, path: str) -> None: ...


def _object_key(ext: str) -> str:
    """ULID 기반 객체 키. 앞 4자리로 샤딩 — 로컬·S3 공통 경로 형식."""
    name = f"{new_ulid()}{ext}"
    return os.path.join(name[:4], name)


class LocalStorage:
    def __init__(self, base: str) -> None:
        self.base = Path(base)
        self.base.mkdir(parents=True, exist_ok=True)

    def save(self, data: bytes, ext: str) -> str:
        rel = _object_key(ext)
        full = self.base / rel
        full.parent.mkdir(parents=True, exist_ok=True)
        full.write_bytes(data)
        return rel

    def _resolved(self, path: str) -> Path:
        full = (self.base / path).resolve()
        if not full.is_relative_to(self.base.resolve()):
            raise ValueError("path traversal")
        return full

    def read(self, path: str) -> bytes:
        return self._resolved(path).read_bytes()

    def delete(self, path: str) -> None:
        """best-effort 삭제 — 없거나 실패해도 예외를 올리지 않는다."""
        try:
            self._resolved(path).unlink(missing_ok=True)
        except Exception:
            pass


class S3Storage:
    """S3 호환 오브젝트 스토리지(Cloudflare R2, AWS S3, NCP Object Storage 등)."""

    def __init__(
        self,
        *,
        bucket: str,
        endpoint_url: str,
        access_key: str,
        secret_key: str,
        region: str = "auto",
    ) -> None:
        import boto3  # 지연 임포트 — 로컬 백엔드만 쓰면 불필요

        self.bucket = bucket
        self._client = boto3.client(
            "s3",
            endpoint_url=endpoint_url or None,
            aws_access_key_id=access_key or None,
            aws_secret_access_key=secret_key or None,
            region_name=region or "auto",
        )

    def save(self, data: bytes, ext: str) -> str:
        key = _object_key(ext)
        self._client.put_object(Bucket=self.bucket, Key=key, Body=data)
        return key

    def read(self, path: str) -> bytes:
        resp = self._client.get_object(Bucket=self.bucket, Key=path)
        return resp["Body"].read()

    def delete(self, path: str) -> None:
        """best-effort 삭제."""
        try:
            self._client.delete_object(Bucket=self.bucket, Key=path)
        except Exception:
            pass


def get_storage(settings: Settings) -> StorageBackend:
    # 후속 최적화 여지: S3 client 재사용(현재는 호출마다 생성, asyncio.to_thread로 호출됨).
    if settings.storage_backend == "s3":
        return S3Storage(
            bucket=settings.storage_s3_bucket,
            endpoint_url=settings.storage_s3_endpoint,
            access_key=settings.storage_s3_access_key,
            secret_key=settings.storage_s3_secret_key,
            region=settings.storage_s3_region,
        )
    return LocalStorage(settings.storage_local_path)
