import logging
import time
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI, Query, Request, Response
from pydantic import BaseModel, Field

from shipfast.config import Settings, get_settings
from shipfast.db import ItemRepository, PostgresItemRepository
from shipfast.logging_config import setup_logging

log = logging.getLogger("shipfast")


class ItemIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)


class Item(BaseModel):
    id: int
    name: str
    created_at: datetime


def create_app(settings: Settings | None = None, repo: ItemRepository | None = None) -> FastAPI:
    settings = settings or get_settings()
    repo = repo or PostgresItemRepository(settings.db_conninfo)
    setup_logging(settings.log_level)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        repo.open()
        log.info("startup", extra={"fields": {"version": settings.app_version}})
        yield
        repo.close()
        log.info("shutdown")

    app = FastAPI(title="ShipFast", version=settings.app_version, lifespan=lifespan)

    @app.middleware("http")
    async def access_log(request: Request, call_next):
        start = time.perf_counter()
        response = await call_next(request)
        log.info(
            "request",
            extra={
                "fields": {
                    "method": request.method,
                    "path": request.url.path,
                    "status": response.status_code,
                    "duration_ms": round((time.perf_counter() - start) * 1000, 2),
                    "version": settings.app_version,
                }
            },
        )
        return response

    @app.get("/health")
    def health():
        # Liveness: KHÔNG kiểm tra DB. Nếu DB chết mà /health cũng fail, ALB đánh dấu
        # mọi EC2 unhealthy và ASG thay instance liên tục mà không giải quyết được gì.
        return {"status": "ok"}

    @app.get("/ready")
    def ready(response: Response):
        # Readiness: có kiểm tra DB, dùng cho smoke test khi deploy (A5)
        db_ok = repo.ping()
        if not db_ok:
            response.status_code = 503
        return {"status": "ok" if db_ok else "degraded", "db": db_ok}

    @app.get("/version")
    def version():
        # Blue/green: gọi endpoint này để biết bản nào đang nhận traffic
        return {"version": settings.app_version}

    @app.get("/items", response_model=list[Item])
    def list_items(limit: int = Query(default=50, ge=1, le=500)):
        return repo.list_items(limit)

    @app.post("/items", response_model=Item, status_code=201)
    def create_item(item: ItemIn):
        return repo.create_item(item.name)

    return app


app = create_app()
