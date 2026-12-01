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
import urllib.request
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


def main(argv):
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


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
