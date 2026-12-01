"""Lógica del proxy: dominios, resolución de grupos y generación de la configuración de Squid.

El hub calcula TODO aquí; el script de balgppxy solo escribe los archivos que recibe."""
import hashlib
import ipaddress
import json
import re
import unicodedata
from datetime import datetime, timedelta, timezone

from sqlmodel import Session, select

from ..hooks import hooks
from .models import ProxyAsignacion, ProxyDominio, ProxyGrupo, ProxyGrupoLista, ProxyLista, ProxySync

HUB_DIR = "/etc/squid/hub"  # debe coincidir con scripts/proxy-sync.py

SUGERENCIAS = [
    {"id": "facebook", "label": "Facebook", "domains": ["facebook.com", "fbcdn.net", "fbsbx.com", "facebook.net", "fb.com", "messenger.com"]},
    {"id": "instagram", "label": "Instagram", "domains": ["instagram.com", "cdninstagram.com"]},
    {"id": "tiktok", "label": "TikTok", "domains": ["tiktok.com", "tiktokcdn.com", "tiktokv.com", "tiktokcdn-us.com", "byteoversea.com", "ibytedtos.com", "musical.ly"]},
    {"id": "youtube", "label": "YouTube", "domains": ["youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "youtube-nocookie.com"]},
    {"id": "twitter", "label": "X / Twitter", "domains": ["twitter.com", "x.com", "twimg.com", "t.co"]},
    {"id": "netflix", "label": "Netflix", "domains": ["netflix.com", "nflxvideo.net", "nflximg.net", "nflxext.com", "nflxso.net"]},
    {"id": "spotify", "label": "Spotify", "domains": ["spotify.com", "scdn.co", "spotifycdn.com"]},
    {"id": "twitch", "label": "Twitch", "domains": ["twitch.tv", "ttvnw.net", "jtvnw.net", "twitchcdn.net"]},
    {"id": "whatsapp", "label": "WhatsApp Web", "domains": ["whatsapp.com", "whatsapp.net"]},
]


# ------------------------------------------------------------------ nombres y dominios
def slugify(name: str) -> str:
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", s).strip("-")[:48] or "x"


def unique_slug(session: Session, model, name: str) -> str:
    base = slugify(name)
    slug, n = base, 2
    while session.exec(select(model.id).where(model.slug == slug)).first() is not None:
        slug, n = f"{base}-{n}", n + 1
    return slug


_LABEL = re.compile(r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")


def normalize_domain(raw: str) -> str:
    """'https://WWW.Facebook.com/x' -> '.www.facebook.com' (punto inicial = incluye subdominios en Squid)."""
    d = (raw or "").strip().lower()
    d = re.sub(r"^[a-z][a-z0-9+.\-]*://", "", d)
    d = re.split(r"[/?#]", d, maxsplit=1)[0]
    d = d.rsplit("@", 1)[-1]
    d = re.sub(r":\d+$", "", d)
    d = d.strip("*. ")
    try:
        d = d.encode("idna").decode("ascii")
    except UnicodeError:
        raise ValueError(f"'{raw}' no es un dominio válido")
    labels = d.split(".")
    if len(labels) < 2 or not all(_LABEL.match(x) for x in labels) or labels[-1].isdigit():
        raise ValueError(f"'{raw}' no es un dominio válido")
    return "." + d


def compact(domains) -> list[str]:
    """Quita duplicados y subdominios ya cubiertos (Squid avisa si '.a.com' y '.b.a.com' conviven)."""
    out: list[str] = []
    for d in sorted(set(domains), key=lambda x: (x.count("."), x)):
        if not any(d.endswith(o) for o in out):
            out.append(d)
    return sorted(out)


def lista_dominios(session: Session) -> dict[int, list[str]]:
    raw: dict[int, list[str]] = {}
    for d in session.exec(select(ProxyDominio)).all():
        raw.setdefault(d.lista_id, []).append(d.domain)
    return {k: compact(v) for k, v in raw.items()}


def links(session: Session) -> dict[int, list[int]]:
    out: dict[int, list[int]] = {}
    for x in session.exec(select(ProxyGrupoLista).order_by(ProxyGrupoLista.id)).all():
        out.setdefault(x.grupo_id, []).append(x.lista_id)
    return out


# ------------------------------------------------------------------ resolución
def _ipv4(v) -> str | None:
    try:
        ip = ipaddress.ip_address(str(v or "").strip())
    except ValueError:
        return None
    return str(ip) if ip.version == 4 else None


def resolve(session: Session) -> dict:
    """Grupo efectivo de cada equipo: el asignado al equipo gana sobre el de su responsable."""
    grupos = {g.id: g for g in session.exec(select(ProxyGrupo)).all()}
    by_equipo: dict[str, int] = {}
    by_emp: dict[int, int] = {}
    for a in session.exec(select(ProxyAsignacion)).all():
        if a.grupo_id not in grupos:
            continue
        if a.kind == "equipo":
            by_equipo[a.ref] = a.grupo_id
        elif a.ref.isdigit():
            by_emp[int(a.ref)] = a.grupo_id

    rows = []
    for a in sorted(hooks.assets(session), key=lambda x: x["tag"]):
        gid = by_equipo.get(a["tag"])
        origen = "equipo" if gid is not None else None
        if gid is None:
            gid = by_emp.get(a.get("employee_id"))
            origen = "empleado" if gid is not None else None
        ip = _ipv4(a.get("ip"))
        responsable = a.get("employee_name")
        if ip is None:
            estado = "sin_ip"
        elif a.get("employee_id") or responsable:
            estado = "activo"
        else:
            estado = "almacen"  # con IP guardada pero sin responsable: PC en bodega
        rows.append({
            "tag": a["tag"], "equipo": a.get("equipo", ""), "ip": ip, "employee_id": a.get("employee_id"),
            "responsable": responsable, "grupo_id": gid, "origen": origen, "estado": estado,
        })

    por_ip: dict[str, dict[int, list[str]]] = {}
    warnings: list[str] = []
    for r in rows:
        if r["grupo_id"] is None:
            continue
        if r["ip"] is None:
            warnings.append(f"{r['tag']} tiene grupo pero no tiene IP válida: no se aplica")
            continue
        por_ip.setdefault(r["ip"], {}).setdefault(r["grupo_id"], []).append(r["tag"])

    conflictos = {ip for ip, g in por_ip.items() if len(g) > 1}
    ips_by_group: dict[int, list[str]] = {}
    for ip, g in sorted(por_ip.items(), key=lambda kv: ipaddress.ip_address(kv[0])):
        if ip in conflictos:
            tags = [t for ts in g.values() for t in ts]
            warnings.append(f"La IP {ip} está en equipos de grupos distintos ({', '.join(tags)}): queda libre hasta resolverlo")
            continue
        ips_by_group.setdefault(next(iter(g)), []).append(ip)
    for r in rows:
        if r["ip"] in conflictos and r["grupo_id"] is not None:
            r["estado"] = "conflicto"
    return {"rows": rows, "ips_by_group": ips_by_group, "warnings": warnings}


# ------------------------------------------------------------------ configuración de Squid
def build_config(session: Session, res: dict | None = None) -> dict:
    res = res or resolve(session)
    listas = {l.id: l for l in session.exec(select(ProxyLista)).all()}
    doms = lista_dominios(session)
    lk = links(session)
    grupos = sorted(session.exec(select(ProxyGrupo)).all(), key=lambda g: g.slug)

    files: dict[str, str] = {}
    grp_acls: list[str] = []
    rules: list[str] = []
    usadas: set[int] = set()
    for g in grupos:
        ips = res["ips_by_group"].get(g.id)
        if not ips:
            continue
        files[f"grupos/{g.slug}.txt"] = "\n".join(ips) + "\n"
        acl = f"grp_{g.slug}"
        grp_acls.append(f'acl {acl} src "{HUB_DIR}/grupos/{g.slug}.txt"')
        lids = [i for i in lk.get(g.id, []) if doms.get(i)]
        usadas.update(lids)
        rules.append(f"# {g.slug} ({g.policy})")
        verbo = "deny" if g.policy == "estandar" else "allow"
        for i in lids:
            rules.append(f"http_access {verbo} {acl} lst_{listas[i].slug}")
        if g.policy == "restringido":
            rules.append(f"http_access deny {acl}")  # lo que no esté en la lista de trabajo se bloquea

    lst_acls: list[str] = []
    for i in sorted(usadas, key=lambda i: listas[i].slug):
        slug = listas[i].slug
        files[f"listas/{slug}.txt"] = "\n".join(doms[i]) + "\n"
        lst_acls.append(f'acl lst_{slug} dstdomain "{HUB_DIR}/listas/{slug}.txt"')

    head = [
        "# Generado por Balgres IT Hub. NO editar a mano: se sobrescribe en cada sincronización.",
        "# Se incluye desde squid.conf con:  include /etc/squid/hub/hub.conf",
        "",
    ]
    files["hub.conf"] = "\n".join(head + lst_acls + grp_acls + [""] + rules) + "\n"
    version = hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()[:32]
    return {"version": version, "files": files, "warnings": res["warnings"]}


# ------------------------------------------------------------------ estado y resumen
def _aware(d: datetime) -> datetime:
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def sync_estado(session: Session, version_actual: str) -> dict:
    u = session.exec(select(ProxySync).order_by(ProxySync.id.desc())).first()
    if u is None:
        return {"salud": "sin_datos", "al_dia": False, "ultima": None}
    at = _aware(u.at)
    if not u.ok:
        salud = "error"
    elif datetime.now(timezone.utc) - at > timedelta(minutes=15):
        salud = "atrasado"
    else:
        salud = "ok"
    return {
        "salud": salud, "al_dia": bool(u.ok and u.version == version_actual),
        "ultima": {"at": at.isoformat(), "ok": u.ok, "message": u.message, "version": u.version},
    }


def resumen(session: Session) -> dict:
    res = resolve(session)
    cfg = build_config(session, res)
    pol = {g.id: g.policy for g in session.exec(select(ProxyGrupo)).all()}
    por = {"estandar": 0, "restringido": 0, "libre": 0, "sin_ip": 0}
    for r in res["rows"]:
        if r["ip"] is None:
            por["sin_ip"] += 1
        elif r["grupo_id"] is None:
            por["libre"] += 1
        else:
            por[pol[r["grupo_id"]]] += 1
    doms = lista_dominios(session)
    bloq: set[str] = set()
    for gid, lids in links(session).items():
        if pol.get(gid) == "estandar":
            for i in lids:
                bloq.update(doms.get(i, []))
    return {
        "equipos": por,
        "dominios_bloqueados": len(compact(bloq)),
        "grupos": len(pol),
        "listas": len(session.exec(select(ProxyLista.id)).all()),
        "warnings": res["warnings"],
        "sync": sync_estado(session, cfg["version"]),
    }
