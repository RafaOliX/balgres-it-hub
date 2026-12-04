#!/usr/bin/env python3
"""Sincroniza la configuración del proxy desde Balgres IT Hub. Corre en balgppxy como root cada pocos minutos.

- Lee HUB_URL y PROXY_SYNC_TOKEN de /etc/proxy-hub.env.
- Solo ESCRIBE archivos dentro de /etc/squid/hub (rutas validadas). Nunca ejecuta nada que venga del hub.
- Valida con `squid -k parse`; si falla, restaura lo anterior. Si el hub no responde, no toca nada.
Uso: proxy-hub-sync [--dry] [--force]"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import fcntl
import urllib.request
from collections import Counter, defaultdict
from datetime import datetime, timezone
from urllib.parse import urlsplit
from pathlib import Path

ENV_FILE = Path(os.getenv("PROXY_HUB_ENV", "/etc/proxy-hub.env"))
HUB_DIR = Path("/etc/squid/hub")          # debe coincidir con HUB_DIR del hub
STATE_DIR = Path("/var/lib/proxy-hub")
SQUID_CONFS = [Path("/etc/squid/squid.conf"), *sorted(Path("/etc/squid/conf.d").glob("*.conf"))]
PATH_OK = re.compile(r"^(?:(?:grupos|listas)/[a-z0-9_-]{1,64}\.txt|hub\.conf)$")
INCLUDE = re.compile(r"^\s*include\s+/etc/squid/hub/hub\.conf\s*$", re.M)
STUB = "# Sin configuración del hub todavía\n"


def log(msg):
    print(msg, flush=True)


def load_env():
    env = {}
    for line in ENV_FILE.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip().strip('"').strip("'")
    return env


def call(method, url, token, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"X-Service-Token": token, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read()
    return json.loads(raw) if raw else None


def snapshot(dest):
    for sub in ("grupos", "listas"):
        if (HUB_DIR / sub).exists():
            shutil.copytree(HUB_DIR / sub, dest / sub)
    if (HUB_DIR / "hub.conf").exists():
        shutil.copy2(HUB_DIR / "hub.conf", dest / "hub.conf")


def restore(src):
    for sub in ("grupos", "listas"):
        shutil.rmtree(HUB_DIR / sub, ignore_errors=True)
        if (src / sub).exists():
            shutil.copytree(src / sub, HUB_DIR / sub)
    if (src / "hub.conf").exists():
        shutil.copy2(src / "hub.conf", HUB_DIR / "hub.conf")
    else:
        (HUB_DIR / "hub.conf").write_text(STUB)  # que el include de squid.conf nunca apunte a un archivo inexistente


def write_all(files):
    HUB_DIR.mkdir(parents=True, exist_ok=True)
    for sub in ("grupos", "listas"):
        d = HUB_DIR / sub
        d.mkdir(exist_ok=True)
        wanted = {n.split("/", 1)[1] for n in files if n.startswith(sub + "/")}
        for f in d.glob("*.txt"):
            if f.name not in wanted:
                f.unlink()
    for name, content in files.items():
        dest = HUB_DIR / name
        tmp = dest.with_name(dest.name + ".tmp")
        tmp.write_text(content)
        os.chmod(tmp, 0o644)
        os.replace(tmp, dest)
    os.chmod(HUB_DIR, 0o755)


def validate():
    r = subprocess.run(["squid", "-k", "parse"], capture_output=True, text=True, timeout=90)
    out = (r.stdout + r.stderr).strip()
    if r.returncode != 0 or "FATAL" in out:
        return False, "squid -k parse falló: " + " | ".join(out.splitlines()[-4:])
    return True, ""


def include_ok():
    return any(INCLUDE.search(p.read_text()) for p in SQUID_CONFS if p.exists())


def report(base, token, version, ok, message):
    try:
        call("POST", f"{base}/api/herramientas/proxy/sync/report", token,
             {"version": version[:64], "ok": ok, "message": message[:480]})
    except (OSError, ValueError) as e:
        log(f"No se pudo reportar al hub: {e}")


def do_sync(argv):
    dry, force = "--dry" in argv, "--force" in argv
    try:
        env = load_env()
    except OSError as e:
        log(f"No se pudo leer {ENV_FILE}: {e}")
        return 2
    base, token = env.get("HUB_URL", "").rstrip("/"), env.get("PROXY_SYNC_TOKEN", "")
    if not base or not token:
        log("Faltan HUB_URL o PROXY_SYNC_TOKEN en " + str(ENV_FILE))
        return 2
    try:
        cfg = call("GET", f"{base}/api/herramientas/proxy/sync/config", token)
    except (OSError, ValueError) as e:
        log(f"Hub no disponible ({e}); se conserva la configuración actual")
        return 1

    files, version = cfg.get("files"), str(cfg.get("version", ""))
    bad = [k for k in files if not PATH_OK.match(k)] if isinstance(files, dict) else ["?"]
    if bad or "hub.conf" not in files or not all(isinstance(v, str) for v in files.values()):
        msg = f"Configuración recibida no válida (rutas: {bad[:3]}); no se aplicó nada"
        log(msg)
        report(base, token, version, False, msg)
        return 1

    for w in cfg.get("warnings", []):
        log(f"AVISO: {w}")
    if dry:
        log(f"[dry] versión {version}; archivos: {sorted(files)}")
        return 0

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    vf = STATE_DIR / "version"
    if not force and vf.exists() and vf.read_text().strip() == version:
        report(base, token, version, True, "Sin cambios")
        return 0

    bak = Path(tempfile.mkdtemp(prefix="bak-", dir=STATE_DIR))
    try:
        snapshot(bak)
        write_all(files)
        ok, msg = validate()
        if not ok:
            restore(bak)
            log(msg + " -> se restauró la configuración anterior")
            report(base, token, version, False, msg + " (se conservó la anterior)")
            return 1
        if not include_ok():
            msg = "Falta 'include /etc/squid/hub/hub.conf' en squid.conf: las reglas no están activas"
            log(msg)
            report(base, token, version, False, msg)
            return 1
        r = subprocess.run(["systemctl", "reload", "squid"], capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            msg = "systemctl reload squid falló: " + (r.stderr.strip()[:200] or str(r.returncode))
            log(msg)
            report(base, token, version, False, msg)
            return 1
        vf.write_text(version)
        msg = f"Aplicado: {len(files) - 1} archivo(s) de grupos y listas"
        log(msg)
        report(base, token, version, True, msg)
        return 0
    except Exception as e:  # noqa: BLE001
        restore(bak)
        log(f"Error: {e} -> se restauró la configuración anterior")
        report(base, token, version, False, f"Error: {e}")
        return 1
    finally:
        shutil.rmtree(bak, ignore_errors=True)


# ------------------------------------------------------------------ logs de Squid -> hub
MAX_READ = 20 * 1024 * 1024   # por ejecución; si hay más atraso se continúa en la siguiente
MAX_ROWS = 5000               # límite por envío del endpoint del hub
LOG_STATE = STATE_DIR / "log_state.json"


def domain_of(method, url):
    host = url.rsplit(":", 1)[0] if method == "CONNECT" else (urlsplit(url).hostname or "")
    return host.lower().strip(".")[:255]


MAX_VISITAS = 20000


def parse_log(raw):
    """-> (bloqueos {(minuto, ip, dominio): n}, consumo {(día, ip): [bytes, peticiones]},
           visitas {(día, ip, dominio): [peticiones, bytes]})."""
    blocks, usage, visits = Counter(), defaultdict(lambda: [0, 0]), defaultdict(lambda: [0, 0])
    for line in raw.decode("utf-8", "replace").splitlines():
        p = line.split()
        if len(p) < 7:
            continue
        try:
            ts, size = float(p[0]), int(p[4])
        except ValueError:
            continue
        code, _, status = p[3].partition("/")
        ip = p[2]
        if code.startswith("TCP_DENIED"):
            dom = domain_of(p[5], p[6]) if status == "403" else ""
            if dom:
                blocks[(int(ts) // 60 * 60, ip, dom)] += 1
        else:
            day = datetime.fromtimestamp(ts).strftime("%Y-%m-%d")
            u = usage[(day, ip)]
            u[0] += max(size, 0)
            u[1] += 1
            if status.isdigit() and 200 <= int(status) < 400:   # navegación real, sin errores
                dom = domain_of(p[5], p[6])
                if dom:
                    v = visits[(day, ip, dom)]
                    v[0] += 1
                    v[1] += max(size, 0)
    return blocks, usage, visits


def send_logs(env):
    base, token = env.get("HUB_URL", "").rstrip("/"), env.get("PROXY_SYNC_TOKEN", "")
    path = Path(env.get("SQUID_ACCESS_LOG", "/var/log/squid/access.log"))
    if not base or not token or not path.exists():
        return
    try:
        st = json.loads(LOG_STATE.read_text())
    except (OSError, ValueError):
        st = {}
    stat = path.stat()
    fresh = False
    if st and st.get("inode") == stat.st_ino and 0 <= st.get("offset", 0) <= stat.st_size:
        offset = st["offset"]
    elif st:
        offset = 0                                   # rotación o truncado: archivo nuevo
    else:
        offset = max(0, stat.st_size - MAX_READ)     # primera vez: solo lo reciente
        fresh = offset > 0
    with path.open("rb") as f:
        f.seek(offset)
        raw = f.read(MAX_READ)
    if fresh:                                        # descarta la línea partida del corte
        i = raw.find(b"\n")
        raw, offset = (raw[i + 1:], offset + i + 1) if i >= 0 else (b"", offset + len(raw))
    end = raw.rfind(b"\n")
    if end < 0:
        return
    blocks, usage, visits = parse_log(raw[:end + 1])
    if len(blocks) > MAX_ROWS or len(usage) > MAX_ROWS or len(visits) > MAX_VISITAS:
        log(f"AVISO: demasiadas filas ({len(blocks)} bloqueos, {len(usage)} consumos, {len(visits)} visitas); se envían las mayores")
    bl = sorted(blocks.items(), key=lambda kv: -kv[1])[:MAX_ROWS]
    us = sorted(usage.items(), key=lambda kv: -kv[1][0])[:MAX_ROWS]
    vs = sorted(visits.items(), key=lambda kv: -kv[1][0])[:MAX_VISITAS]
    if bl or us or vs:
        payload = {
            "bloqueos": [{"at": datetime.fromtimestamp(m, timezone.utc).isoformat(), "ip": ip, "domain": d, "hits": n}
                         for (m, ip, d), n in bl],
            "consumo": [{"day": day, "ip": ip, "bytes_total": b, "requests": r} for (day, ip), (b, r) in us],
            "visitas": [{"day": day, "ip": ip, "domain": d, "hits": n, "bytes_total": b} for (day, ip, d), (n, b) in vs],
        }
        try:
            call("POST", f"{base}/api/herramientas/proxy/sync/logs", token, payload)
        except (OSError, ValueError) as e:
            log(f"No se pudieron enviar los logs ({e}); se reintentará")
            return                                   # no avanza el offset
        log(f"Logs enviados: {len(bl)} bloqueo(s), {len(us)} consumo(s), {len(vs)} visita(s)")
    tmp = LOG_STATE.with_name(LOG_STATE.name + ".tmp")
    tmp.write_text(json.dumps({"inode": stat.st_ino, "offset": offset + end + 1}))
    os.replace(tmp, LOG_STATE)


def show_top(env, n=15):
    """Terminal: lo más visitado y bloqueado en el access.log local (últimos 20 MB). No toca el hub ni el estado."""
    path = Path(env.get("SQUID_ACCESS_LOG", "/var/log/squid/access.log"))
    try:
        with path.open("rb") as f:
            size = f.seek(0, 2)
            start = max(0, size - MAX_READ)
            f.seek(start)
            raw = f.read()
    except OSError as e:
        log(f"No se pudo leer {path}: {e}")
        return 1
    if start > 0:
        raw = raw[raw.find(b"\n") + 1:]
    blocks, _usage, visits = parse_log(raw)
    sites, ips, bloq = Counter(), Counter(), Counter()
    for (_d, ip, dom), (hits, _b) in visits.items():
        sites[dom] += hits
        ips[ip] += hits
    for (_m, ip, dom), hits in blocks.items():
        bloq[(ip, dom)] += hits
    print(f"== Sitios más visitados ({path.name}, últimos {MAX_READ // 1024 // 1024} MB) ==")
    for d, c in sites.most_common(n):
        print(f"{c:>8}  {d}")
    print("\n== Equipos que más navegan ==")
    for i, c in ips.most_common(n):
        print(f"{c:>8}  {i}")
    print("\n== Bloqueos (IP -> dominio) ==")
    for (i, d), c in bloq.most_common(n):
        print(f"{c:>8}  {i} -> {d}")
    return 0


def main(argv):
    if "--top" in argv:                              # sudo proxy-hub-sync --top
        try:
            env = load_env()
        except OSError:
            env = {}
        return show_top(env)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(STATE_DIR / "lock", "w") as lk:
        try:
            fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            log("Ya hay una sincronización en curso")
            return 3
        rc = do_sync(argv)
        if "--dry" not in argv:
            try:
                send_logs(load_env())
            except Exception as e:  # noqa: BLE001
                log(f"Logs: {e}")
        return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
