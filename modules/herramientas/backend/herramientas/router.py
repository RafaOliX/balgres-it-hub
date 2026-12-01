"""Router FastAPI del módulo herramientas (prefijo /api/herramientas). Cada herramienta nueva se monta aquí."""
from fastapi import APIRouter
from sqlmodel import SQLModel

from contacts.db import engine

from . import models  # noqa: F401  (registra las tablas antes de create_all)
from .proxy.router import router as proxy_router
from .proxy.sync import sync_router

__all__ = ["router", "sync_router", "init_db"]

router = APIRouter(prefix="/herramientas", tags=["herramientas"])


def init_db() -> None:
    SQLModel.metadata.create_all(engine)


@router.get("/health")
async def health() -> dict[str, str]:
    return {"module": "herramientas", "status": "ok"}


router.include_router(proxy_router)
