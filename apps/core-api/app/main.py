import asyncio
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi import Depends, FastAPI
from contacts.common import current_user
from sqlmodel import select
from .auth import User

from .auth import admin_router, auth_router, auth_username, guard, init_auth
from contacts import init_db as contacts_init_db
from contacts import router as contacts_router
from inventario import init_db as inventario_init_db
from inventario import router as inventario_router
from redes import init_db as redes_init_db
from redes import router as redes_router
from redes.router import periodic_ping
from notas import init_db as notas_init_db
from notas import router as notas_router
from planos import init_db as planos_init_db
from planos import router as planos_router
from tickets import init_db as tickets_init_db
from tickets import router as tickets_router
from tickets.hooks import hooks as tickets_hooks
from herramientas import init_db as herramientas_init_db
from herramientas import router as herramientas_router
from herramientas import sync_router as herramientas_sync_router
from herramientas.hooks import hooks as herramientas_hooks
from herramientas.proxy.models import ProxyAsignacion
from contacts.models import Employee
from inventario.models import ItAsset
from redes import service as redes_service


@asynccontextmanager
async def lifespan(_app: FastAPI):
    task = None
    try:
        minutes = int(os.getenv("REDES_PING_MINUTES", "5") or 0)
    except ValueError:
        minutes = 5
    if minutes > 0:
        task = asyncio.create_task(periodic_ping(minutes))
    yield
    if task:
        task.cancel()


app = FastAPI(
    lifespan=lifespan,
    title="Balgres IT Hub API",
    version="0.2.0",
    description="API central del departamento de IT",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.add_middleware(GZipMiddleware, minimum_size=1000)


@app.get("/healthz")
async def healthz() -> dict[str, str]:
    return {"status": "ok", "service": "core-api"}

# Endpoint para la app Android
@app.get("/app/version")
async def app_version():
    return {
        "version": "1.0.0",
        "min_version": "1.0.0",
        "apk_url": "/apk/app-release.apk" # Ruta relativa servida por Caddy
    }

contacts_init_db()
inventario_init_db()
redes_init_db()
notas_init_db()
planos_init_db()
tickets_init_db()
herramientas_init_db()
init_auth()

def _ticket_users(session):
    rows = session.exec(select(User).where(User.active == True).order_by(User.username)).all()  # noqa: E712
    return [{"username": u.username, "full_name": u.full_name} for u in rows]


tickets_hooks.users = _ticket_users


def _proxy_assets(session):
    # Activos vivos y finales con su IP (dato técnico "IP"); herramientas no importa inventario.
    rows = session.exec(
        select(ItAsset).where(ItAsset.deleted_at.is_(None), ItAsset.is_draft == False).order_by(ItAsset.asset_tag)  # noqa: E712
    ).all()
    # Mapa tag -> grupo_id (para que el frontend sepa en qué grupo está cada equipo)
    asignaciones = {a.ref: a.grupo_id for a in session.exec(select(ProxyAsignacion)).all()}
    out = []
    for a in rows:
        raw = redes_service.ip_from_specs(a.specs)
        out.append({
            "tag": a.asset_tag,
            "equipo": f"{a.category} {a.brand} {a.model}".strip(),
            "ip": redes_service.parse_ip(raw) if raw else None,
            "employee_id": a.employee_id,
            "employee_name": a.assigned_to,
            "grupo_id": asignaciones.get(a.asset_tag),  # NUEVO
            "category": a.category,                      # NUEVO
        })
    return out


def _proxy_employees(session):
    return [{"id": e.id, "name": e.name, "active": e.active} for e in session.exec(select(Employee).order_by(Employee.name)).all()]


herramientas_hooks.assets = _proxy_assets
herramientas_hooks.employees = _proxy_employees

# El historial y la custodia registran al usuario autenticado, no "admin".
app.dependency_overrides[current_user] = auth_username

app.include_router(auth_router, prefix="/api")
app.include_router(admin_router, prefix="/api")
app.include_router(contacts_router, prefix="/api", dependencies=[Depends(guard("contactos"))])
app.include_router(inventario_router, prefix="/api", dependencies=[Depends(guard("inventario"))])
app.include_router(redes_router, prefix="/api", dependencies=[Depends(guard("redes"))])
app.include_router(notas_router, prefix="/api", dependencies=[Depends(guard("notas"))])
app.include_router(planos_router, prefix="/api", dependencies=[Depends(guard("planos"))])
app.include_router(tickets_router, prefix="/api", dependencies=[Depends(guard("tickets"))])
app.include_router(herramientas_router, prefix="/api", dependencies=[Depends(guard("herramientas"))])
# ÚNICO router sin sesión de usuario: lo consume balgppxy con X-Service-Token (PROXY_SYNC_TOKEN). Sin token configurado responde 503.
app.include_router(herramientas_sync_router, prefix="/api")