"""Módulo de herramientas de TI. Primera sección: proxy (Squid)."""
from .router import init_db, router, sync_router

__all__ = ["router", "sync_router", "init_db"]
