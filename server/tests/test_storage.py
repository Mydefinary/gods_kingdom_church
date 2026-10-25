"""storage 백엔드 테스트 — LocalStorage 라운드트립·삭제·traversal, S3Storage 위임."""
from unittest import mock

import pytest

from app.config import Settings
from app.storage import LocalStorage, S3Storage, get_storage


def test_local_save_read_roundtrip(tmp_path):
    s = LocalStorage(str(tmp_path))
    path = s.save(b"hello", ".txt")
    assert path.endswith(".txt")
    assert s.read(path) == b"hello"


def test_local_delete(tmp_path):
    s = LocalStorage(str(tmp_path))
    path = s.save(b"x", ".bin")
    s.delete(path)
    with pytest.raises(Exception):
        s.read(path)


def test_local_delete_missing_is_noop(tmp_path):
    s = LocalStorage(str(tmp_path))
    s.delete("00aa/nonexistent.bin")  # 예외 없어야 한다


def test_local_path_traversal_blocked(tmp_path):
    s = LocalStorage(str(tmp_path))
    with pytest.raises(ValueError):
        s.read("../../etc/passwd")


def test_get_storage_local_default(tmp_path):
    settings = Settings(storage_backend="local", storage_local_path=str(tmp_path))
    assert isinstance(get_storage(settings), LocalStorage)


def test_s3_save_read_delete_delegates():
    with mock.patch("boto3.client") as mk:
        client = mk.return_value
        client.get_object.return_value = {"Body": mock.Mock(read=lambda: b"img")}
        s = S3Storage(
            bucket="b", endpoint_url="https://r2", access_key="a", secret_key="s"
        )
        key = s.save(b"img", ".jpg")
        assert key.endswith(".jpg")
        client.put_object.assert_called_once()
        assert s.read(key) == b"img"
        client.get_object.assert_called_once_with(Bucket="b", Key=key)
        s.delete(key)
        client.delete_object.assert_called_once_with(Bucket="b", Key=key)


def test_s3_delete_swallows_errors():
    with mock.patch("boto3.client") as mk:
        mk.return_value.delete_object.side_effect = RuntimeError("boom")
        s = S3Storage(bucket="b", endpoint_url="", access_key="", secret_key="")
        s.delete("k")  # 예외를 올리지 않아야 한다


def test_get_storage_s3():
    with mock.patch("boto3.client"):
        settings = Settings(
            storage_backend="s3",
            storage_s3_bucket="b",
            storage_s3_endpoint="https://r2",
            storage_s3_access_key="a",
            storage_s3_secret_key="s",
        )
        assert isinstance(get_storage(settings), S3Storage)
