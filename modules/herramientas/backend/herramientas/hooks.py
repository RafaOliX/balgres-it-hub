"""Puntos de extensión de herramientas: core-api los registra al arrancar (herramientas no importa inventario ni contacts)."""


class _Hooks:
    def __init__(self) -> None:
        # Activos vivos y finales: [{"tag","equipo","ip","employee_id","employee_name"}]. "ip" ya viene normalizada o None.
        self.assets = lambda session: []
        # Empleados: [{"id","name","active"}]
        self.employees = lambda session: []


hooks = _Hooks()
