"""Endpoints del script de balgppxy.

ÚNICA excepción sin sesión de usuario: se autentican con el header X-Service-Token (PROXY_SYNC_TOKEN del .env.prod).
No se montan bajo guard(); sin token configurado responden 503, nunca quedan abiertos."""
import hmac
import os
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, Header, HTTPException
from sqlmodel import Session, select

from contacts.db import get_session

from . import service
from .models import ProxySync
from .logs import ingest_logs
from .schemas import LogsIn, ReportIn

MAX_REPORTES = 200


def service_token(x_service_token: str | None = Header(default=None)) -> None:
    expected = os.getenv("PROXY_SYNC_TOKEN", "").strip()
    if not expected:
        raise HTTPException(503, detail="Sincronización deshabilitada: falta PROXY_SYNC_TOKEN en el servidor")
    if not x_service_token or not hmac.compare_digest(x_service_token.strip().encode(), expected.encode()):
        raise HTTPException(401, detail="Token de servicio inválido")


sync_router = APIRouter(prefix="/herramientas/proxy/sync", tags=["herramientas-sync"], dependencies=[Depends(service_token)])


@sync_router.get("/config")
def config(session: Session = Depends(get_session)):
    return service.build_config(session)


@sync_router.post("/report", status_code=204)
def report(payload: ReportIn, session: Session = Depends(get_session)):
    last = session.exec(select(ProxySync).order_by(ProxySync.id.desc())).first()
    if last and (last.version, last.ok, last.message) == (payload.version, payload.ok, payload.message):
        last.at = datetime.now(timezone.utc)  # latido: mismo estado, solo renueva la hora
        session.add(last)
    else:
        session.add(ProxySync(version=payload.version, ok=payload.ok, message=payload.message))
    session.flush()
    for i in session.exec(select(ProxySync.id).order_by(ProxySync.id.desc()).offset(MAX_REPORTES)).all():
        row = session.get(ProxySync, i)
        if row:
            session.delete(row)
    session.commit()


@sync_router.post("/logs", status_code=204)
def logs(payload: LogsIn, session: Session = Depends(get_session)):
    """Bloqueos y consumo del access.log. Sin sesión de usuario: X-Service-Token, igual que /config y /report."""
    ingest_logs(session, payload)
