"""Schemas Pydantic del proxy."""
import re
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
