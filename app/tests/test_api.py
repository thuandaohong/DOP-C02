import pytest
from fastapi.testclient import TestClient

from shipfast.config import Settings
from shipfast.db import InMemoryItemRepository
from shipfast.main import create_app


@pytest.fixture
def repo():
    return InMemoryItemRepository()


@pytest.fixture
def client(repo):
    settings = Settings(
        app_version="test-sha",
        log_level="WARNING",
        db_host="unused",
        db_port=5432,
        db_name="unused",
        db_user="unused",
        db_password="unused",
    )
    with TestClient(create_app(settings=settings, repo=repo)) as c:
        yield c


def test_health(client):
    assert client.get("/health").json() == {"status": "ok"}


def test_health_ok_even_when_db_down(client, repo):
    repo.healthy = False
    assert client.get("/health").status_code == 200


def test_ready_reports_db(client, repo):
    assert client.get("/ready").status_code == 200
    repo.healthy = False
    r = client.get("/ready")
    assert r.status_code == 503
    assert r.json()["db"] is False


def test_version(client):
    assert client.get("/version").json() == {"version": "test-sha"}


def test_create_and_list_items(client):
    r = client.post("/items", json={"name": "first"})
    assert r.status_code == 201
    assert r.json()["name"] == "first"
    client.post("/items", json={"name": "second"})

    items = client.get("/items").json()
    assert [i["name"] for i in items] == ["second", "first"]


@pytest.mark.parametrize("body", [{"name": ""}, {}, {"name": "x" * 101}])
def test_create_item_validation(client, body):
    assert client.post("/items", json=body).status_code == 422


def test_list_limit_validation(client):
    assert client.get("/items?limit=0").status_code == 422
