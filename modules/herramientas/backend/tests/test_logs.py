from datetime import datetime, timezone

from conftest import BASE, SYNC

H = {"X-Service-Token": "t0k3n"}


def _envio(client, monkeypatch, body):
    monkeypatch.setenv("PROXY_SYNC_TOKEN", "t0k3n")
    return client.post(f"{SYNC}/logs", json=body, headers=H)


def test_ingesta_exige_token(client, monkeypatch):
    monkeypatch.setenv("PROXY_SYNC_TOKEN", "t0k3n")
    assert client.post(f"{SYNC}/logs", json={}).status_code == 401


def test_ingesta_acumula_consumo_y_consulta(client, monkeypatch):
    ahora = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    hoy = ahora.date().isoformat()
    body = {
        "bloqueos": [
            {"at": ahora.isoformat(), "ip": "192.0.0.10", "domain": "WWW.Facebook.com", "hits": 3},
            {"at": ahora.isoformat(), "ip": "192.0.0.10", "domain": "www.facebook.com", "hits": 2},
            {"at": ahora.isoformat(), "ip": "no-es-ip", "domain": "x.com", "hits": 9},   # se descarta
        ],
        "consumo": [{"day": hoy, "ip": "192.0.0.10", "bytes_total": 4_000_000_000, "requests": 10}],
    }
    assert _envio(client, monkeypatch, body).status_code == 204
    assert _envio(client, monkeypatch, {"consumo": [{"day": hoy, "ip": "192.0.0.10", "bytes_total": 500, "requests": 1}]}).status_code == 204

    r = client.get(f"{BASE}/logs/resumen", params={"motivo": "todos"}).json()
    assert r["bloqueos_total"] == 5
    assert r["top_dominios"][0] == {"domain": "www.facebook.com", "hits": 5}
    assert r["top_ips_bloqueadas"][0]["tag"] == "PC-001"
    assert r["consumo"]["bytes_total"] == 4_000_000_500 and r["consumo"]["requests_total"] == 11

    lista = client.get(f"{BASE}/logs/bloqueos", params={"q": "face", "motivo": "todos"}).json()
    assert len(lista) == 2 and lista[0]["responsable"] == "Ana"
    assert client.get(f"{BASE}/logs/bloqueos", params={"q": "tiktok", "motivo": "todos"}).json() == []


def test_forzar_sync_sin_configurar_da_503(client, monkeypatch):
    monkeypatch.delenv("PROXY_SSH_HOST", raising=False)
    assert client.post(f"{BASE}/forzar-sync").status_code == 503


def test_motivo_del_bloqueo_y_visitas(client, monkeypatch):
    from conftest import asignar, grupo, lista
    g = grupo(client, "Emp", "estandar", [lista(client, "Redes", ["facebook.com"])])
    asignar(client, "equipo", "PC-001", g["id"])          # 192.0.0.10 en grupo; 192.0.0.12 sin grupo
    ahora = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    hoy = ahora.date().isoformat()
    at = ahora.isoformat()
    body = {
        "bloqueos": [
            {"at": at, "ip": "192.0.0.10", "domain": "m.facebook.com", "hits": 2},   # hub
            {"at": at, "ip": "192.0.0.10", "domain": "tiktok.com", "hits": 1},       # ajeno: no está en listas
            {"at": at, "ip": "192.0.0.12", "domain": "facebook.com", "hits": 4},     # ajeno: IP sin grupo
        ],
        "visitas": [
            {"day": hoy, "ip": "192.0.0.10", "domain": "Google.com", "hits": 7, "bytes_total": 100},
            {"day": hoy, "ip": "192.0.0.12", "domain": "google.com", "hits": 3, "bytes_total": 50},
        ],
    }
    assert _envio(client, monkeypatch, body).status_code == 204
    assert _envio(client, monkeypatch, {"visitas": [body["visitas"][0]]}).status_code == 204   # acumula

    r = client.get(f"{BASE}/logs/resumen").json()
    assert (r["bloqueos_total"], r["bloqueos_hub"], r["bloqueos_ajenos"]) == (2, 2, 5)
    assert [x["domain"] for x in r["top_dominios"]] == ["m.facebook.com"]
    assert client.get(f"{BASE}/logs/resumen", params={"motivo": "todos"}).json()["bloqueos_total"] == 7

    assert len(client.get(f"{BASE}/logs/bloqueos").json()) == 1
    todos = client.get(f"{BASE}/logs/bloqueos", params={"motivo": "todos"}).json()
    assert sorted(x["motivo"] for x in todos) == ["ajeno", "ajeno", "hub"]

    v = client.get(f"{BASE}/logs/visitas").json()
    assert v[0]["domain"] == "google.com" and v[0]["ips"] == 2
    e = client.get(f"{BASE}/logs/visitas/equipos").json()
    assert e[0]["ip"] == "192.0.0.10" and e[0]["tag"] == "PC-001" and e[0]["hits"] == 14
    assert client.get(f"{BASE}/logs/visitas", params={"ip": "192.0.0.12"}).json()[0]["hits"] == 3
