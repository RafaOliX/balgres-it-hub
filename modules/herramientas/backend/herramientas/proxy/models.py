"""Modelos del proxy. Tablas: proxy_* (sin FKs a otros módulos: equipos y empleados se guardan como texto/número)."""
from datetime import date, datetime, timezone
from typing import Optional

from sqlalchemy import BigInteger, Column, UniqueConstraint
from sqlmodel import Field, SQLModel


def _now() -> datetime:
    return datetime.now(timezone.utc)


class ProxyGrupo(SQLModel, table=True):
    __tablename__ = "proxy_grupos"
    id: Optional[int] = Field(default=None, primary_key=True)
    name: str = Field(max_length=64, unique=True, index=True)
    slug: str = Field(max_length=64, unique=True, index=True)  # nombre de archivo/ACL; no cambia al renombrar
    policy: str = Field(default="estandar", max_length=16)     # estandar | restringido
    color: str = Field(default="#2563EB", max_length=7)
    notes: Optional[str] = Field(default=None, max_length=300)
    created_at: datetime = Field(default_factory=_now)


class ProxyLista(SQLModel, table=True):
    __tablename__ = "proxy_listas"
    id: Optional[int] = Field(default=None, primary_key=True)
    name: str = Field(max_length=64, unique=True, index=True)
    slug: str = Field(max_length=64, unique=True, index=True)
    notes: Optional[str] = Field(default=None, max_length=300)
    created_at: datetime = Field(default_factory=_now)


class ProxyDominio(SQLModel, table=True):
    __tablename__ = "proxy_dominios"
    __table_args__ = (UniqueConstraint("lista_id", "domain"),)
    id: Optional[int] = Field(default=None, primary_key=True)
    lista_id: int = Field(foreign_key="proxy_listas.id", ondelete="CASCADE", index=True)
    domain: str = Field(max_length=255)  # normalizado, con punto inicial: ".facebook.com"


class ProxyGrupoLista(SQLModel, table=True):
    __tablename__ = "proxy_grupo_listas"
    __table_args__ = (UniqueConstraint("grupo_id", "lista_id"),)
    id: Optional[int] = Field(default=None, primary_key=True)
    grupo_id: int = Field(foreign_key="proxy_grupos.id", ondelete="CASCADE", index=True)
    lista_id: int = Field(foreign_key="proxy_listas.id", ondelete="CASCADE", index=True)


class ProxyAsignacion(SQLModel, table=True):
    """Grupo de un equipo (ref = tag) o de un empleado (ref = id). El equipo gana sobre el empleado."""
    __tablename__ = "proxy_asignaciones"
    __table_args__ = (UniqueConstraint("kind", "ref"),)
    id: Optional[int] = Field(default=None, primary_key=True)
    kind: str = Field(max_length=16)  # equipo | empleado
    ref: str = Field(max_length=64)
    grupo_id: int = Field(foreign_key="proxy_grupos.id", ondelete="CASCADE", index=True)
    updated_by: str = Field(default="admin", max_length=64)


class ProxySync(SQLModel, table=True):
    """Reportes del script de balgppxy (se conservan los últimos 200)."""
    __tablename__ = "proxy_sync"
    id: Optional[int] = Field(default=None, primary_key=True)
    at: datetime = Field(default_factory=_now, index=True)
    ok: bool = Field(default=True)
    version: str = Field(default="", max_length=64)
    message: str = Field(default="", max_length=500)


class ProxyBloqueo(SQLModel, table=True):
    """Bloqueos (TCP_DENIED/403) agregados por minuto, IP y dominio. Los envía proxy-sync.py."""
    __tablename__ = "proxy_bloqueos"
    id: Optional[int] = Field(default=None, primary_key=True)
    at: datetime = Field(index=True)
    ip: str = Field(max_length=45, index=True)
    domain: str = Field(max_length=255, index=True)
    hits: int = Field(default=1)


class ProxyConsumo(SQLModel, table=True):
    """Consumo de ancho de banda por día e IP (suma de lo servido, sin contar bloqueos)."""
    __tablename__ = "proxy_consumo"
    __table_args__ = (UniqueConstraint("day", "ip"),)
    id: Optional[int] = Field(default=None, primary_key=True)
    day: date = Field(index=True)
    ip: str = Field(max_length=45)
    bytes_total: int = Field(default=0, sa_column=Column(BigInteger, nullable=False))  # BigInteger: INTEGER se desborda a 2 GB
    requests: int = Field(default=0)


class ProxyVisita(SQLModel, table=True):
    """Navegación permitida (2xx/3xx) agregada por día, IP y dominio. La envía proxy-sync.py."""
    __tablename__ = "proxy_visitas"
    __table_args__ = (UniqueConstraint("day", "ip", "domain"),)
    id: Optional[int] = Field(default=None, primary_key=True)
    day: date = Field(index=True)
    ip: str = Field(max_length=45, index=True)
    domain: str = Field(max_length=255, index=True)
    hits: int = Field(default=0)
    bytes_total: int = Field(default=0, sa_column=Column(BigInteger, nullable=False))
