from conftest import ASSETS, BASE, SYNC, asignar, config, grupo, lista

from herramientas.hooks import hooks
from herramientas.proxy import service


def test_health(client):
    assert client.get("/api/herramientas/health").json()["module"] == "herramientas"


# ------------------------------------------------------------------ dominios
def test_dominios_se_normalizan_y_validan(client):
    l = lista(client, "Redes sociales")
    r = client.post(f"{BASE}/listas/{l['id']}/dominios", json={"domains": ["https://WWW.Facebook.com/login", "*.tiktok.com", "tiktok.com", "x.com:443"]})
    assert r.status_code == 201
    assert r.json()["domains"] == [".tiktok.com", ".www.facebook.com", ".x.com"]
    for malo in ("localhost", "192.168.1.1", "a b.com"):
        assert client.post(f"{BASE}/listas/{l['id']}/dominios", json={"domains": [malo]}).status_code == 422
    assert client.delete(f"{BASE}/listas/{l['id']}/dominios", params={"domain": "x.com"}).status_code == 204
    assert client.delete(f"{BASE}/listas/{l['id']}/dominios", params={"domain": "x.com"}).status_code == 404


def test_compactar_quita_subdominios_cubiertos():
    assert service.compact([".facebook.com", ".www.facebook.com", ".xfacebook.com"]) == [".facebook.com", ".xfacebook.com"]


def test_sugerencias_son_dominios_validos():
    for s in service.SUGERENCIAS:
        for d in s["domains"]:
            service.normalize_domain(d)


def test_slug_sin_tildes_y_unico(client):
    a = grupo(client, "Excepción Luis")
    assert a["slug"] == "excepcion-luis"
    assert lista(client, "Excepcion  luis!")["slug"] == "excepcion-luis"   # otra tabla: mismo slug permitido


# ------------------------------------------------------------------ grupos y listas
def test_grupo_valida_duplicados_y_borrado_limpia(client):
    assert client.post(f"{BASE}/grupos", json={"name": "X", "policy": "libre"}).status_code == 422
    assert client.post(f"{BASE}/grupos", json={"name": "X", "color": "rojo"}).status_code == 422
    g = grupo(client, "Jefes")
    assert client.post(f"{BASE}/grupos", json={"name": "jefes"}).status_code == 409
    assert client.post(f"{BASE}/grupos", json={"name": "Z", "lista_ids": [999]}).status_code == 404
    asignar(client, "equipo", "PC-001", g["id"])
    r = client.put(f"{BASE}/grupos/{g['id']}", json={"name": "Jefatura", "policy": "restringido", "color": "#ff0000"})
    assert r.json()["name"] == "Jefatura" and r.json()["slug"] == "jefes" and r.json()["color"] == "#FF0000"
    assert client.delete(f"{BASE}/grupos/{g['id']}").status_code == 204
    assert all(f["grupo_id"] is None for f in client.get(f"{BASE}/equipos").json())


def test_lista_en_uso_no_se_borra(client):
    l = lista(client, "Redes", ["facebook.com"])
    g = grupo(client, "Empleados", listas=[l])
    assert client.delete(f"{BASE}/listas/{l['id']}").status_code == 400
    client.put(f"{BASE}/grupos/{g['id']}", json={"name": "Empleados"})
    assert client.delete(f"{BASE}/listas/{l['id']}").status_code == 204


# ------------------------------------------------------------------ asignación y herencia
def test_herencia_por_empleado_y_prioridad_del_equipo(client, monkeypatch):
    sup = grupo(client, "Supervisores")
    emp = grupo(client, "Empleados")
    asignar(client, "empleado", "1", sup["id"])        # Ana
    asignar(client, "equipo", "PC-002", emp["id"])     # gana sobre el grupo de Ana
    asignar(client, "equipo", "PC-003", emp["id"])
    filas = {r["tag"]: r for r in client.get(f"{BASE}/equipos").json()}
    assert (filas["PC-001"]["grupo_id"], filas["PC-001"]["origen"]) == (sup["id"], "empleado")
    assert (filas["PC-002"]["grupo_id"], filas["PC-002"]["origen"]) == (emp["id"], "equipo")
    assert filas["PC-004"]["grupo_id"] is None and filas["PC-004"]["estado"] == "almacen"
    assert filas["PC-005"]["estado"] == "sin_ip"
    files = config(client, monkeypatch)["files"]
    assert files["grupos/supervisores.txt"] == "192.0.0.10\n"
    assert files["grupos/empleados.txt"] == "192.0.0.11\n192.0.0.12\n"


def test_pc_en_almacen_solo_entra_por_asignacion_directa(client, monkeypatch):
    g = grupo(client, "Empleados")
    assert "grupos/empleados.txt" not in config(client, monkeypatch)["files"]
    asignar(client, "equipo", "PC-004", g["id"])
    assert config(client, monkeypatch)["files"]["grupos/empleados.txt"] == "192.0.0.13\n"


def test_ip_repetida_en_grupos_distintos_queda_libre(client, monkeypatch):
    dup = [dict(ASSETS[0]), {**ASSETS[1], "ip": ASSETS[0]["ip"]}]
    monkeypatch.setattr(hooks, "assets", lambda s: dup)
    a, b = grupo(client, "A"), grupo(client, "B")
    asignar(client, "equipo", "PC-001", a["id"])
    asignar(client, "equipo", "PC-002", b["id"])
    cfg = config(client, monkeypatch)
    assert not any(k.startswith("grupos/") for k in cfg["files"])
    assert "192.0.0.10" in cfg["warnings"][0]
    assert {r["estado"] for r in client.get(f"{BASE}/equipos").json()} == {"conflicto"}


def test_asignar_valida_y_quita(client):
    g = grupo(client, "G")
    put = lambda **kw: client.put(f"{BASE}/asignaciones", json=kw)  # noqa: E731
    assert put(kind="equipo", ref="NOPE-1", grupo_id=g["id"]).status_code == 404
    assert put(kind="empleado", ref="99", grupo_id=g["id"]).status_code == 404
    assert put(kind="equipo", ref="PC-001", grupo_id=9999).status_code == 404
    r = client.post(f"{BASE}/asignaciones/lote", json={"kind": "equipo", "refs": ["PC-001", "PC-003"], "grupo_id": g["id"]})
    assert r.status_code == 200 and r.json()["actualizados"] == 2
    assert {x["tag"] for x in client.get(f"{BASE}/equipos").json() if x["grupo_id"] == g["id"]} == {"PC-001", "PC-003"}
    client.post(f"{BASE}/asignaciones/lote", json={"kind": "equipo", "refs": ["PC-001", "PC-003"], "grupo_id": None})
    assert all(x["grupo_id"] is None for x in client.get(f"{BASE}/equipos").json())


# ------------------------------------------------------------------ configuración de Squid
def test_sin_grupos_solo_hub_conf(client, monkeypatch):
    assert set(config(client, monkeypatch)["files"]) == {"hub.conf"}


def test_squid_conf_estandar_y_restringido(client, monkeypatch):
    redes = lista(client, "Redes sociales", ["facebook.com", "tiktok.com"])
    trabajo = lista(client, "Trabajo", ["google.com"])
    a = grupo(client, "Contabilidad", "estandar", [redes])
    b = grupo(client, "Soporte", "restringido", [trabajo])
    asignar(client, "equipo", "PC-001", a["id"])
    asignar(client, "equipo", "PC-003", b["id"])
    f = config(client, monkeypatch)["files"]
    conf = f["hub.conf"]
    assert 'acl grp_contabilidad src "/etc/squid/hub/grupos/contabilidad.txt"' in conf
    assert 'acl lst_redes-sociales dstdomain "/etc/squid/hub/listas/redes-sociales.txt"' in conf
    assert "http_access deny grp_contabilidad lst_redes-sociales" in conf
    assert conf.index("acl lst_trabajo") < conf.index("http_access allow")
    assert conf.index("http_access allow grp_soporte lst_trabajo") < conf.index("http_access deny grp_soporte\n")
    assert f["listas/redes-sociales.txt"] == ".facebook.com\n.tiktok.com\n"
    assert f["grupos/soporte.txt"] == "192.0.0.12\n"


# ------------------------------------------------------------------ endpoint del script
def test_endpoint_del_script_exige_token(client, monkeypatch):
    monkeypatch.delenv("PROXY_SYNC_TOKEN", raising=False)
    assert client.get(f"{SYNC}/config", headers={"X-Service-Token": "x"}).status_code == 503
    monkeypatch.setenv("PROXY_SYNC_TOKEN", "secreto")
    assert client.get(f"{SYNC}/config").status_code == 401
    assert client.get(f"{SYNC}/config", headers={"X-Service-Token": "otro"}).status_code == 401
    assert client.post(f"{SYNC}/report", json={"version": "v", "ok": True}).status_code == 401
    assert client.get(f"{SYNC}/config", headers={"X-Service-Token": "secreto"}).status_code == 200


def test_reporte_y_estado(client, monkeypatch):
    assert client.get(f"{BASE}/resumen").json()["sync"]["salud"] == "sin_datos"
    cfg = config(client, monkeypatch)
    h = {"X-Service-Token": "t0k3n"}
    body = {"version": cfg["version"], "ok": True, "message": "ok"}
    assert client.post(f"{SYNC}/report", json=body, headers=h).status_code == 204
    assert client.post(f"{SYNC}/report", json=body, headers=h).status_code == 204   # latido: no duplica
    s = client.get(f"{BASE}/resumen").json()["sync"]
    assert s["salud"] == "ok" and s["al_dia"] is True
    g = grupo(client, "G")
    asignar(client, "equipo", "PC-001", g["id"])
    assert client.get(f"{BASE}/resumen").json()["sync"]["al_dia"] is False
    client.post(f"{SYNC}/report", json={"version": "x", "ok": False, "message": "falló"}, headers=h)
    assert client.get(f"{BASE}/resumen").json()["sync"]["salud"] == "error"


def test_resumen_cuenta_equipos_por_politica(client):
    a = grupo(client, "A", "estandar", [lista(client, "L", ["facebook.com"])])
    b = grupo(client, "B", "restringido")
    asignar(client, "equipo", "PC-001", a["id"])
    asignar(client, "equipo", "PC-003", b["id"])
    r = client.get(f"{BASE}/resumen").json()
    assert r["equipos"] == {"estandar": 1, "restringido": 1, "libre": 2, "sin_ip": 1}
    assert r["dominios_bloqueados"] == 1
