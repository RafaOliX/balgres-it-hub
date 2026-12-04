"""Bloqueos, navegación y consumo leídos del access.log de Squid. Los envía proxy-sync.py.

Permisos (guard en main.py): GET = herramientas.ver. La ingesta vive en sync.py (X-Service-Token).
Motivo de un bloqueo: 'hub' = lo explica una regla del hub (IP en un grupo + dominio en sus listas, o
grupo restringido y dominio fuera de la lista); 'ajeno' = cualquier otro (deny all, reglas propias del squid.conf)."""
import ipaddress
import math
import os
from collections import Counter
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, Query
from sqlalchemy import delete, func, or_
from sqlmodel import Session, select

from contacts.db import get_session

from . import service
from .models import ProxyBloqueo, ProxyConsumo, ProxyGrupo, ProxyVisita
from .schemas import LogsIn

logs_router = APIRouter(prefix="/logs")

MOTIVOS = "^(hub|ajeno|todos)$"


def _utc(d: datetime) -> datetime:
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def _iso(d: datetime | None) -> str | None:
    return _utc(d).isoformat() if d else None


def _ip_ok(v: str) -> bool:
    try:
        ipaddress.ip_address(v)
        return True
    except ValueError:
        return False


def _retencion() -> int:
    try:
        return max(1, int(os.getenv("PROXY_LOG_DAYS", "30") or 30))
    except ValueError:
        return 30


def _desde_dia(horas: int):
    return datetime.now(timezone.utc).date() - timedelta(days=max(1, math.ceil(horas / 24)) - 1)


# ------------------------------------------------------------------ ingesta
def ingest_logs(session: Session, p: LogsIn) -> None:
    """Guarda lo recibido (IPs inválidas se descartan) y borra lo que pasó la retención."""
    for b in p.bloqueos:
        if _ip_ok(b.ip) and b.domain.strip():
            session.add(ProxyBloqueo(at=_utc(b.at), ip=b.ip, domain=b.domain.strip().lower()[:255], hits=b.hits))

    actuales: dict[tuple, ProxyConsumo] = {}
    dias = {c.day for c in p.consumo}
    if dias:
        for r in session.exec(select(ProxyConsumo).where(ProxyConsumo.day.in_(dias))).all():
            actuales[(r.day, r.ip)] = r
    for c in p.consumo:
        if not _ip_ok(c.ip):
            continue
        row = actuales.get((c.day, c.ip))
        if row is None:
            row = ProxyConsumo(day=c.day, ip=c.ip, bytes_total=0, requests=0)
            actuales[(c.day, c.ip)] = row
        row.bytes_total += c.bytes_total
        row.requests += c.requests
        session.add(row)

    vact: dict[tuple, ProxyVisita] = {}
    vdias = {v.day for v in p.visitas}
    if vdias:
        for r in session.exec(select(ProxyVisita).where(ProxyVisita.day.in_(vdias))).all():
            vact[(r.day, r.ip, r.domain)] = r
    for v in p.visitas:
        dom = v.domain.strip().lower()[:255]
        if not _ip_ok(v.ip) or not dom:
            continue
        row = vact.get((v.day, v.ip, dom))
        if row is None:
            row = ProxyVisita(day=v.day, ip=v.ip, domain=dom, hits=0, bytes_total=0)
            vact[(v.day, v.ip, dom)] = row
        row.hits += v.hits
        row.bytes_total += v.bytes_total
        session.add(row)

    limite = datetime.now(timezone.utc) - timedelta(days=_retencion())
    session.exec(delete(ProxyBloqueo).where(ProxyBloqueo.at < limite))
    session.exec(delete(ProxyConsumo).where(ProxyConsumo.day < limite.date()))
    session.exec(delete(ProxyVisita).where(ProxyVisita.day < limite.date()))
    session.commit()


# ------------------------------------------------------------------ equipos y clasificación
def _equipos_por_ip(session: Session) -> dict[str, dict]:
    return {r["ip"]: r for r in service.resolve(session)["rows"] if r["ip"]}


def _quien(eq: dict, ip: str) -> dict:
    r = eq.get(ip) or {}
    return {"tag": r.get("tag"), "responsable": r.get("responsable")}


def _clasificador(session: Session, eq: dict[str, dict]):
    pol = {g.id: g.policy for g in session.exec(select(ProxyGrupo)).all()}
    doms = service.lista_dominios(session)
    lk = service.links(session)

    def motivo(ip: str, domain: str) -> str:
        r = eq.get(ip)
        gid = r["grupo_id"] if r else None
        if gid is None or r["estado"] == "conflicto":
            return "ajeno"
        ds = [d for i in lk.get(gid, []) for d in doms.get(i, [])]
        coincide = any(domain == d[1:] or domain.endswith(d) for d in ds)
        if pol.get(gid) == "restringido":
            return "ajeno" if coincide else "hub"   # fuera de la lista permitida = bloqueo del hub
        return "hub" if coincide else "ajeno"

    return motivo


# ------------------------------------------------------------------ bloqueos
@logs_router.get("/bloqueos")
def bloqueos(horas: int = Query(24, ge=1, le=720), q: str | None = None, motivo: str = Query("hub", pattern=MOTIVOS),
             limit: int = Query(200, ge=1, le=1000), session: Session = Depends(get_session)):
    desde = datetime.now(timezone.utc) - timedelta(hours=horas)
    stmt = select(ProxyBloqueo).where(ProxyBloqueo.at >= desde)
    if q and q.strip():
        t = q.strip()
        stmt = stmt.where(or_(ProxyBloqueo.ip.contains(t, autoescape=True), ProxyBloqueo.domain.contains(t.lower(), autoescape=True)))
    eq = _equipos_por_ip(session)
    clasif = _clasificador(session, eq)
    out = []
    for r in session.exec(stmt.order_by(ProxyBloqueo.at.desc()).limit(5000)).all():
        m = clasif(r.ip, r.domain)
        if motivo != "todos" and m != motivo:
            continue
        out.append({"at": _iso(r.at), "ip": r.ip, "domain": r.domain, "hits": r.hits, "motivo": m, **_quien(eq, r.ip)})
        if len(out) >= limit:
            break
    return out


@logs_router.get("/resumen")
def resumen_logs(horas: int = Query(24, ge=1, le=720), motivo: str = Query("hub", pattern=MOTIVOS),
                 session: Session = Depends(get_session)):
    desde = datetime.now(timezone.utc) - timedelta(hours=horas)
    eq = _equipos_por_ip(session)
    clasif = _clasificador(session, eq)

    hits = func.sum(ProxyBloqueo.hits)
    filas = session.exec(
        select(ProxyBloqueo.ip, ProxyBloqueo.domain, hits).where(ProxyBloqueo.at >= desde).group_by(ProxyBloqueo.ip, ProxyBloqueo.domain)
    ).all()
    tot = {"hub": 0, "ajeno": 0}
    por_dom: Counter = Counter()
    por_ip: Counter = Counter()
    for ip, dom, n in filas:
        m, n = clasif(ip, dom), int(n or 0)
        tot[m] += n
        if motivo in ("todos", m):
            por_dom[dom] += n
            por_ip[ip] += n
    ultima = session.exec(select(func.max(ProxyBloqueo.at))).one()

    desde_dia = _desde_dia(horas)
    cf = ProxyConsumo.day >= desde_dia
    sb, sr = func.sum(ProxyConsumo.bytes_total), func.sum(ProxyConsumo.requests)
    tot_b, tot_r = session.exec(select(func.coalesce(sb, 0), func.coalesce(sr, 0)).where(cf)).one()
    c_ip = session.exec(select(ProxyConsumo.ip, sb, sr).where(cf).group_by(ProxyConsumo.ip).order_by(sb.desc()).limit(15)).all()
    c_dia = session.exec(select(ProxyConsumo.day, sb).where(cf).group_by(ProxyConsumo.day).order_by(ProxyConsumo.day)).all()

    return {
        "horas": horas,
        "motivo": motivo,
        "bloqueos_total": tot["hub"] if motivo == "hub" else tot["ajeno"] if motivo == "ajeno" else tot["hub"] + tot["ajeno"],
        "bloqueos_hub": tot["hub"],
        "bloqueos_ajenos": tot["ajeno"],
        "ultima_actividad": _iso(ultima),
        "top_dominios": [{"domain": d, "hits": n} for d, n in por_dom.most_common(10)],
        "top_ips_bloqueadas": [{"ip": i, "hits": n, **_quien(eq, i)} for i, n in por_ip.most_common(10)],
        "consumo": {
            "desde": desde_dia.isoformat(),
            "bytes_total": int(tot_b), "requests_total": int(tot_r),
            "por_ip": [{"ip": i, "bytes": int(b), "requests": int(r), **_quien(eq, i)} for i, b, r in c_ip],
            "por_dia": [{"day": d.isoformat(), "bytes": int(b)} for d, b in c_dia],
        },
    }


# ------------------------------------------------------------------ navegación (tráfico permitido)
@logs_router.get("/visitas")
def visitas(horas: int = Query(24, ge=1, le=720), q: str | None = None, ip: str | None = None,
            limit: int = Query(100, ge=1, le=500), session: Session = Depends(get_session)):
    """Sitios más visitados (agrupados por dominio). Con ip: solo lo que visitó ese equipo."""
    f = [ProxyVisita.day >= _desde_dia(horas)]
    if ip and ip.strip():
        f.append(ProxyVisita.ip == ip.strip())
    if q and q.strip():
        f.append(ProxyVisita.domain.contains(q.strip().lower(), autoescape=True))
    h, b, n = func.sum(ProxyVisita.hits), func.sum(ProxyVisita.bytes_total), func.count(func.distinct(ProxyVisita.ip))
    rows = session.exec(select(ProxyVisita.domain, h, b, n).where(*f).group_by(ProxyVisita.domain).order_by(h.desc()).limit(limit)).all()
    return [{"domain": d, "hits": int(x), "bytes": int(y or 0), "ips": int(z)} for d, x, y, z in rows]


@logs_router.get("/visitas/equipos")
def visitas_equipos(horas: int = Query(24, ge=1, le=720), q: str | None = None,
                    limit: int = Query(100, ge=1, le=500), session: Session = Depends(get_session)):
    """Quién navega (agrupado por IP). q filtra por IP o por sitio visitado ('quién entra a youtube')."""
    f = [ProxyVisita.day >= _desde_dia(horas)]
    if q and q.strip():
        t = q.strip()
        f.append(or_(ProxyVisita.ip.contains(t, autoescape=True), ProxyVisita.domain.contains(t.lower(), autoescape=True)))
    h, b, n = func.sum(ProxyVisita.hits), func.sum(ProxyVisita.bytes_total), func.count(func.distinct(ProxyVisita.domain))
    rows = session.exec(select(ProxyVisita.ip, h, b, n).where(*f).group_by(ProxyVisita.ip).order_by(h.desc()).limit(limit)).all()
    eq = _equipos_por_ip(session)
    return [{"ip": i, "hits": int(x), "bytes": int(y or 0), "dominios": int(z), **_quien(eq, i)} for i, x, y, z in rows]
