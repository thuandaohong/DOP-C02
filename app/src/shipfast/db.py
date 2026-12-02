"""Tầng truy cập dữ liệu. Có Protocol để test thay bằng repo giả, không cần Postgres."""

from datetime import datetime
from typing import Protocol

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

SCHEMA = """
CREATE TABLE IF NOT EXISTS items (
    id         SERIAL PRIMARY KEY,
    name       TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
"""


class ItemRepository(Protocol):
    def open(self) -> None: ...
    def close(self) -> None: ...
    def ping(self) -> bool: ...
    def list_items(self, limit: int) -> list[dict]: ...
    def create_item(self, name: str) -> dict: ...


class PostgresItemRepository:
    def __init__(self, conninfo: str) -> None:
        # open=False: tạo object chưa kết nối, để import module không cần DB
        self._pool = ConnectionPool(
            conninfo, min_size=1, max_size=5, open=False, kwargs={"row_factory": dict_row}
        )

    def open(self) -> None:
        self._pool.open(wait=True, timeout=30)
        # Lab thì tạo bảng lúc khởi động là đủ; production thật nên dùng migration (Alembic)
        with self._pool.connection() as conn:
            conn.execute(SCHEMA)

    def close(self) -> None:
        self._pool.close()

    def ping(self) -> bool:
        try:
            with self._pool.connection(timeout=2) as conn:
                conn.execute("SELECT 1")
            return True
        except Exception:
            return False

    def list_items(self, limit: int) -> list[dict]:
        with self._pool.connection() as conn:
            return conn.execute(
                "SELECT id, name, created_at FROM items ORDER BY id DESC LIMIT %s", (limit,)
            ).fetchall()

    def create_item(self, name: str) -> dict:
        with self._pool.connection() as conn:
            return conn.execute(
                "INSERT INTO items (name) VALUES (%s) RETURNING id, name, created_at", (name,)
            ).fetchone()


class InMemoryItemRepository:
    """Dùng cho unit test."""

    def __init__(self) -> None:
        self._items: list[dict] = []
        self.healthy = True

    def open(self) -> None: ...
    def close(self) -> None: ...

    def ping(self) -> bool:
        return self.healthy

    def list_items(self, limit: int) -> list[dict]:
        return list(reversed(self._items))[:limit]

    def create_item(self, name: str) -> dict:
        item = {"id": len(self._items) + 1, "name": name, "created_at": datetime.now()}
        self._items.append(item)
        return item
