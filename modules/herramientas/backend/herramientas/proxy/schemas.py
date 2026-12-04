"""Schemas Pydantic del proxy."""
import re
from datetime import date, datetime
from typing import List, Literal, Optional

from pydantic import BaseModel, Field, field_validator

Policy = Literal["estandar", "restringido"]
Kind = Literal["equipo", "empleado"]


def _blank(v):
    if isinstance(v, str):
        v = " ".join(v.split())
        return v or None
    return v


def _name(v: str) -> str:
    v = " ".join((v or "").split())
    if not v:
        raise ValueError("El nombre es obligatorio")
    return v


class GrupoIn(BaseModel):
    name: str = Field(min_length=1, max_length=64)
    policy: Policy = "estandar"
    color: str = "#2563EB"
    notes: Optional[str] = Field(default=None, max_length=300)
    lista_ids: List[int] = []

    @field_validator("name")
    @classmethod
    def _n(cls, v: str) -> str:
        return _name(v)

    @field_validator("color")
    @classmethod
    def _c(cls, v: str) -> str:
        if not re.fullmatch(r"#[0-9A-Fa-f]{6}", v or ""):
            raise ValueError("Color inválido: usa #RRGGBB")
        return v.upper()

    @field_validator("notes")
    @classmethod
    def _no(cls, v):
        return _blank(v)


class ListaIn(BaseModel):
    name: str = Field(min_length=1, max_length=64)
    notes: Optional[str] = Field(default=None, max_length=300)

    @field_validator("name")
    @classmethod
    def _n(cls, v: str) -> str:
        return _name(v)

    @field_validator("notes")
    @classmethod
    def _no(cls, v):
        return _blank(v)


class DominiosIn(BaseModel):
    domains: List[str] = Field(min_length=1, max_length=200)


class AsignacionIn(BaseModel):
    kind: Kind
    ref: str = Field(min_length=1, max_length=64)
    grupo_id: Optional[int] = None  # None = quitar (queda libre)


class AsignacionLoteIn(BaseModel):
    kind: Kind
    refs: List[str] = Field(min_length=1, max_length=500)
    grupo_id: Optional[int] = None


class ReportIn(BaseModel):
    version: str = Field(default="", max_length=64)
    ok: bool
    message: str = Field(default="", max_length=500)


class BloqueoIn(BaseModel):
    at: datetime
    ip: str = Field(max_length=45)
    domain: str = Field(max_length=255)
    hits: int = Field(default=1, ge=1, le=10_000_000)


class ConsumoIn(BaseModel):
    day: date
    ip: str = Field(max_length=45)
    bytes_total: int = Field(ge=0)
    requests: int = Field(ge=0)


class VisitaIn(BaseModel):
    day: date
    ip: str = Field(max_length=45)
    domain: str = Field(max_length=255)
    hits: int = Field(ge=1, le=10_000_000)
    bytes_total: int = Field(default=0, ge=0)


class LogsIn(BaseModel):
    bloqueos: List[BloqueoIn] = Field(default=[], max_length=5000)
    consumo: List[ConsumoIn] = Field(default=[], max_length=5000)
    visitas: List[VisitaIn] = Field(default=[], max_length=20000)
