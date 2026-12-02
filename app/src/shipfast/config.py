"""Toàn bộ config đọc từ biến môi trường (12-factor).

Sau này trên EC2/ECS, các biến DB_* sẽ được inject từ Secrets Manager / SSM,
nên code không bao giờ chứa giá trị thật.
"""

import os
from dataclasses import dataclass

from psycopg.conninfo import make_conninfo


@dataclass(frozen=True)
class Settings:
    app_version: str
    log_level: str
    db_host: str
    db_port: int
    db_name: str
    db_user: str
    db_password: str

    @property
    def db_conninfo(self) -> str:
        # make_conninfo tự escape ký tự đặc biệt trong password
        return make_conninfo(
            host=self.db_host,
            port=self.db_port,
            dbname=self.db_name,
            user=self.db_user,
            password=self.db_password,
            connect_timeout=5,
        )


def get_settings() -> Settings:
    return Settings(
        app_version=os.getenv("APP_VERSION", "dev"),
        log_level=os.getenv("LOG_LEVEL", "INFO"),
        db_host=os.getenv("DB_HOST", "localhost"),
        db_port=int(os.getenv("DB_PORT", "5432")),
        db_name=os.getenv("DB_NAME", "shipfast"),
        db_user=os.getenv("DB_USER", "shipfast"),
        db_password=os.getenv("DB_PASSWORD", ""),
    )
