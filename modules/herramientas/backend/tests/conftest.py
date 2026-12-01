"""Los tests usan SQLite temporal: NUNCA tocan la base real."""
import os
import tempfile

_TMP = tempfile.mkdtemp(prefix="herramientas-tests-")
os.environ["DATABASE_URL"] = f"sqlite:///{_TMP}/test.db"   # forzado, no setdefault

import pytest  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlmodel import SQLModel  # noqa: E402

from contacts.db import engine  # noqa: E402
from herramientas import router, sync_router  # noqa: E402
from herramientas.hooks import hooks  # noqa: E402

assert engine.dialect.name == "sqlite", "los tests deben correr contra SQLite"

BASE = "/api/herramientas/proxy"
SYNC = f"{BASE}/sync"

ASSETS = [
    {"tag": "PC-001", "equipo": "Computadora Dell", "ip": "192.0.0.10", "employee_id": 1, "employee_name": "Ana"},
    {"tag": "PC-002", "equipo": "Computadora HP", "ip": "192.0.0.11", "employee_id": 1, "employee_name": "Ana"},
    {"tag": "PC-003", "equipo": "Computadora Lenovo", "ip": "192.0.0.12", "employee_id": 2, "employee_name": "Luis"},
    {"tag": "PC-004", "equipo": "Computadora guardada", "ip": "192.0.0.13", "employee_id": None, "employee_name": None},
    {"tag": "PC-005", "equipo": "Computadora sin IP", "ip": None, "employee_id": 3, "employee_name": "Eva"},
]
EMPLOYEES = [{"id": 1, "name": "Ana", "active": True}, {"id": 2, "name": "Luis", "active": True}, {"id": 3, "name": "Eva", "active": True}]


@pytest.fixture(autouse=True)
def _fresh_db():
    SQLModel.metadata.drop_all(engine)
    SQLModel.metadata.create_all(engine)
    yield


@pytest.fixture(autouse=True)
def _inventario(monkeypatch):
    monkeypatch.setattr(hooks, "assets", lambda s: [dict(a) for a in ASSETS])
    monkeypatch.setattr(hooks, "employees", lambda s: [dict(e) for e in EMPLOYEES])


@pytest.fixture()
def client():
    app = FastAPI()
    app.include_router(router, prefix="/api")
    app.include_router(sync_router, prefix="/api")
    return TestClient(app)


def lista(client, name, domains=()):
    l = client.post(f"{BASE}/listas", json={"name": name}).json()
    if domains:
        l = client.post(f"{BASE}/listas/{l['id']}/dominios", json={"domains": list(domains)}).json()
    return l


def grupo(client, name, policy="estandar", listas=()):
    r = client.post(f"{BASE}/grupos", json={"name": name, "policy": policy, "lista_ids": [x["id"] for x in listas]})
    assert r.status_code == 201, r.text
    return r.json()


def asignar(client, kind, ref, gid):
    r = client.put(f"{BASE}/asignaciones", json={"kind": kind, "ref": ref, "grupo_id": gid})
    assert r.status_code == 200, r.text


def config(client, monkeypatch):
    monkeypatch.setenv("PROXY_SYNC_TOKEN", "t0k3n")
    r = client.get(f"{SYNC}/config", headers={"X-Service-Token": "t0k3n"})
    assert r.status_code == 200, r.text
    return r.json()
