"""Router de la sección proxy (/api/herramientas/proxy). Permisos: herramientas.ver / editar / eliminar (guard en main.py)."""
from collections import Counter

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlmodel import Session, select

from contacts.common import current_user
from contacts.db import get_session

from ..hooks import hooks
from . import service
from .models import ProxyAsignacion, ProxyDominio, ProxyGrupo, ProxyGrupoLista, ProxyLista
from .schemas import AsignacionIn, AsignacionLoteIn, DominiosIn, GrupoIn, ListaIn
from . import ssh
from .logs import logs_router

router = APIRouter(prefix="/proxy")


# ------------------------------------------------------------------ helpers
def _grupo_or_404(session: Session, gid: int) -> ProxyGrupo:
    g = session.get(ProxyGrupo, gid)
    if not g:
        raise HTTPException(404, detail="Grupo no encontrado")
    return g


def _lista_or_404(session: Session, lid: int) -> ProxyLista:
    l = session.get(ProxyLista, lid)
    if not l:
        raise HTTPException(404, detail="Lista no encontrada")
    return l


def _check_name(session: Session, model, name: str, msg: str, own_id: int | None = None) -> None:
    for x in session.exec(select(model)).all():
        if x.id != own_id and x.name.lower() == name.lower():
            raise HTTPException(409, detail=f"{msg} '{x.name}'")


def _check_listas(session: Session, ids: list[int]) -> list[int]:
    ids = list(dict.fromkeys(ids))
    found = set(session.exec(select(ProxyLista.id).where(ProxyLista.id.in_(ids))).all()) if ids else set()
    for i in ids:
        if i not in found:
            raise HTTPException(404, detail=f"Lista no encontrada (id {i})")
    return ids


def _set_links(session: Session, gid: int, ids: list[int]) -> None:
    for x in session.exec(select(ProxyGrupoLista).where(ProxyGrupoLista.grupo_id == gid)).all():
        session.delete(x)
    session.flush()  # evita chocar con el índice único si se vuelve a insertar el mismo par
    for i in ids:
        session.add(ProxyGrupoLista(grupo_id=gid, lista_id=i))


def _grupos_out(session: Session) -> list[dict]:
    res = service.resolve(session)
    equipos = Counter(r["grupo_id"] for r in res["rows"] if r["grupo_id"] is not None)
    emps = Counter(a.grupo_id for a in session.exec(select(ProxyAsignacion).where(ProxyAsignacion.kind == "empleado")).all())
    listas = {l.id: l for l in session.exec(select(ProxyLista)).all()}
    lk = service.links(session)
    out = []
    for g in session.exec(select(ProxyGrupo).order_by(ProxyGrupo.name)).all():
        ids = [i for i in lk.get(g.id, []) if i in listas]
        out.append({
            "id": g.id, "name": g.name, "slug": g.slug, "policy": g.policy, "color": g.color, "notes": g.notes,
            "lista_ids": ids, "listas": [{"id": i, "name": listas[i].name} for i in ids],
            "equipos": equipos.get(g.id, 0), "empleados": emps.get(g.id, 0),
        })
    return out


def _grupo_one(session: Session, gid: int) -> dict:
    return next(x for x in _grupos_out(session) if x["id"] == gid)


def _listas_out(session: Session) -> list[dict]:
    doms: dict[int, list[str]] = {}
    for d in session.exec(select(ProxyDominio).order_by(ProxyDominio.domain)).all():
        doms.setdefault(d.lista_id, []).append(d.domain)
    grupos = {g.id: g for g in session.exec(select(ProxyGrupo)).all()}
    usa: dict[int, list[dict]] = {}
    for gid, lids in service.links(session).items():
        if gid in grupos:
            for i in lids:
                usa.setdefault(i, []).append({"id": gid, "name": grupos[gid].name})
    return [
        {"id": l.id, "name": l.name, "slug": l.slug, "notes": l.notes, "domains": doms.get(l.id, []), "grupos": usa.get(l.id, [])}
        for l in session.exec(select(ProxyLista).order_by(ProxyLista.name)).all()
    ]


def _lista_one(session: Session, lid: int) -> dict:
    return next(x for x in _listas_out(session) if x["id"] == lid)


# ------------------------------------------------------------------ resumen, vista previa, sugerencias
@router.get("/resumen")
def resumen(session: Session = Depends(get_session)):
    return service.resumen(session)


@router.get("/vista-previa")
def vista_previa(session: Session = Depends(get_session)):
    """Lo mismo que recibirá el script de balgppxy (sin token, con sesión de usuario)."""
    return service.build_config(session)


@router.get("/sugerencias")
def sugerencias():
    return service.SUGERENCIAS


# ------------------------------------------------------------------ grupos
@router.get("/grupos")
def listar_grupos(session: Session = Depends(get_session)):
    return _grupos_out(session)


@router.post("/grupos", status_code=201)
def crear_grupo(payload: GrupoIn, session: Session = Depends(get_session)):
    _check_name(session, ProxyGrupo, payload.name, "Ya existe un grupo llamado")
    ids = _check_listas(session, payload.lista_ids)
    g = ProxyGrupo(name=payload.name, slug=service.unique_slug(session, ProxyGrupo, payload.name),
                   policy=payload.policy, color=payload.color, notes=payload.notes)
    session.add(g)
    session.flush()
    _set_links(session, g.id, ids)
    session.commit()
    return _grupo_one(session, g.id)


@router.put("/grupos/{gid}")
def actualizar_grupo(gid: int, payload: GrupoIn, session: Session = Depends(get_session)):
    g = _grupo_or_404(session, gid)
    _check_name(session, ProxyGrupo, payload.name, "Ya existe un grupo llamado", gid)
    ids = _check_listas(session, payload.lista_ids)
    g.name, g.policy, g.color, g.notes = payload.name, payload.policy, payload.color, payload.notes  # el slug no cambia
    session.add(g)
    _set_links(session, gid, ids)
    session.commit()
    return _grupo_one(session, gid)


@router.delete("/grupos/{gid}", status_code=204)
def eliminar_grupo(gid: int, session: Session = Depends(get_session)):
    g = _grupo_or_404(session, gid)
    for model in (ProxyAsignacion, ProxyGrupoLista):
        for x in session.exec(select(model).where(model.grupo_id == gid)).all():
            session.delete(x)
    session.flush()
    session.delete(g)
    session.commit()


# ------------------------------------------------------------------ listas de sitios
@router.get("/listas")
def listar_listas(session: Session = Depends(get_session)):
    return _listas_out(session)


@router.post("/listas", status_code=201)
def crear_lista(payload: ListaIn, session: Session = Depends(get_session)):
    _check_name(session, ProxyLista, payload.name, "Ya existe una lista llamada")
    l = ProxyLista(name=payload.name, slug=service.unique_slug(session, ProxyLista, payload.name), notes=payload.notes)
    session.add(l)
    session.commit()
    return _lista_one(session, l.id)


@router.put("/listas/{lid}")
def actualizar_lista(lid: int, payload: ListaIn, session: Session = Depends(get_session)):
    l = _lista_or_404(session, lid)
    _check_name(session, ProxyLista, payload.name, "Ya existe una lista llamada", lid)
    l.name, l.notes = payload.name, payload.notes
    session.add(l)
    session.commit()
    return _lista_one(session, lid)


@router.delete("/listas/{lid}", status_code=204)
def eliminar_lista(lid: int, session: Session = Depends(get_session)):
    l = _lista_or_404(session, lid)
    usan = session.exec(select(ProxyGrupoLista).where(ProxyGrupoLista.lista_id == lid)).all()
    if usan:
        nombres = ", ".join(session.get(ProxyGrupo, x.grupo_id).name for x in usan if session.get(ProxyGrupo, x.grupo_id))
        raise HTTPException(400, detail=f"La lista está en uso por: {nombres}. Quítala de esos grupos primero")
    for d in session.exec(select(ProxyDominio).where(ProxyDominio.lista_id == lid)).all():
        session.delete(d)
    session.flush()
    session.delete(l)
    session.commit()


@router.post("/listas/{lid}/dominios", status_code=201)
def agregar_dominios(lid: int, payload: DominiosIn, session: Session = Depends(get_session)):
    _lista_or_404(session, lid)
    ok: list[str] = []
    malos: list[str] = []
    for raw in payload.domains:
        try:
            ok.append(service.normalize_domain(raw))
        except ValueError:
            malos.append(raw.strip()[:60])
    if malos:
        raise HTTPException(422, detail="Dominio no válido: " + ", ".join(malos[:5]))
    tengo = {d.domain for d in session.exec(select(ProxyDominio).where(ProxyDominio.lista_id == lid)).all()}
    for d in dict.fromkeys(ok):
        if d not in tengo:
            session.add(ProxyDominio(lista_id=lid, domain=d))
    session.commit()
    return _lista_one(session, lid)


@router.delete("/listas/{lid}/dominios", status_code=204)
def quitar_dominio(lid: int, domain: str = Query(min_length=1), session: Session = Depends(get_session)):
    _lista_or_404(session, lid)
    try:
        d = service.normalize_domain(domain)
    except ValueError as e:
        raise HTTPException(422, detail=str(e))
    row = session.exec(select(ProxyDominio).where(ProxyDominio.lista_id == lid, ProxyDominio.domain == d)).first()
    if not row:
        raise HTTPException(404, detail="Ese dominio no está en la lista")
    session.delete(row)
    session.commit()


# ------------------------------------------------------------------ equipos, empleados y asignaciones
@router.get("/equipos")
def equipos(session: Session = Depends(get_session)):
    return service.resolve(session)["rows"]


@router.get("/empleados")
def empleados(session: Session = Depends(get_session)):
    res = service.resolve(session)
    n = Counter(r["employee_id"] for r in res["rows"] if r["employee_id"] is not None)
    asig = {a.ref: a.grupo_id for a in session.exec(select(ProxyAsignacion).where(ProxyAsignacion.kind == "empleado")).all()}
    return [
        {"id": e["id"], "name": e["name"], "active": e.get("active", True), "grupo_id": asig.get(str(e["id"])), "equipos": n.get(e["id"], 0)}
        for e in hooks.employees(session)
    ]


def _apply(session: Session, kind: str, refs: list[str], grupo_id: int | None, user: str) -> dict:
    if grupo_id is not None:
        _grupo_or_404(session, grupo_id)
    refs = list(dict.fromkeys(r.strip() for r in refs if r.strip()))
    if kind == "equipo":
        validos = {a["tag"] for a in hooks.assets(session)}
        donde = "el inventario"
    else:
        validos = {str(e["id"]) for e in hooks.employees(session)}
        donde = "los empleados"
    faltan = [r for r in refs if r not in validos]
    if faltan:
        raise HTTPException(404, detail=f"No existe en {donde}: {', '.join(faltan[:5])}")
    actuales = {a.ref: a for a in session.exec(
        select(ProxyAsignacion).where(ProxyAsignacion.kind == kind, ProxyAsignacion.ref.in_(refs))).all()} if refs else {}
    for r in refs:
        row = actuales.get(r)
        if grupo_id is None:
            if row:
                session.delete(row)
        elif row:
            row.grupo_id, row.updated_by = grupo_id, user
            session.add(row)
        else:
            session.add(ProxyAsignacion(kind=kind, ref=r, grupo_id=grupo_id, updated_by=user))
    session.commit()
    return {"actualizados": len(refs)}


@router.put("/asignaciones")
def asignar(payload: AsignacionIn, session: Session = Depends(get_session), user: str = Depends(current_user)):
    return _apply(session, payload.kind, [payload.ref], payload.grupo_id, user)


@router.post("/asignaciones/lote")
def asignar_lote(payload: AsignacionLoteIn, session: Session = Depends(get_session), user: str = Depends(current_user)):
    return _apply(session, payload.kind, payload.refs, payload.grupo_id, user)


# ------------------------------------------------------------------ logs y sincronización inmediata
router.include_router(logs_router)


@router.post("/forzar-sync")
def forzar_sync():
    """Ejecuta proxy-hub-sync --force en el servidor Squid por SSH. Permiso: herramientas.editar (POST, guard en main.py)."""
    return ssh.forzar_sync()
