"""Dispara proxy-hub-sync en el servidor Squid por SSH.

Seguridad: la llave se valida contra known_hosts (RejectPolicy) y en el servidor debe estar atada a un
comando fijo (ver authorized_keys con command=...). Este módulo nunca ejecuta nada que venga de la petición."""
import os
import socket
import threading

from fastapi import HTTPException

_lock = threading.Lock()  # una sola sincronización a la vez desde este backend


def forzar_sync() -> dict:
    host = os.getenv("PROXY_SSH_HOST", "").strip()
    user = os.getenv("PROXY_SSH_USER", "").strip()
    if not host or not user:
        raise HTTPException(503, detail="Sincronización inmediata deshabilitada: faltan PROXY_SSH_HOST y PROXY_SSH_USER en el servidor")
    key = os.getenv("PROXY_SSH_KEY", "/run/proxy-ssh/id_ed25519")
    known = os.getenv("PROXY_SSH_KNOWN_HOSTS", "/run/proxy-ssh/known_hosts")
    cmd = os.getenv("PROXY_SSH_CMD", "sudo -n /usr/local/bin/proxy-hub-sync --force")
    try:
        port = int(os.getenv("PROXY_SSH_PORT", "22") or 22)
    except ValueError:
        port = 22
    if not (os.path.exists(key) and os.path.exists(known)):
        raise HTTPException(503, detail="Faltan la llave SSH o known_hosts en /run/proxy-ssh (ver secrets/proxy-ssh)")
    if not _lock.acquire(blocking=False):
        raise HTTPException(429, detail="Ya hay una sincronización en curso")

    import paramiko  # import tardío: los tests no lo necesitan

    client = paramiko.SSHClient()
    try:
        client.load_host_keys(known)
        client.set_missing_host_key_policy(paramiko.RejectPolicy())
        client.connect(host, port=port, username=user, key_filename=key, timeout=10, auth_timeout=10,
                       banner_timeout=10, allow_agent=False, look_for_keys=False)
        _in, out, _err = client.exec_command(cmd, timeout=60)
        out.channel.set_combine_stderr(True)
        salida = out.read().decode("utf-8", "replace")
        code = out.channel.recv_exit_status()
    except socket.timeout:
        raise HTTPException(504, detail="El servidor Squid no respondió a tiempo")
    except paramiko.AuthenticationException:
        raise HTTPException(502, detail="El servidor Squid rechazó la llave SSH")
    except paramiko.SSHException as e:
        raise HTTPException(502, detail=f"Error SSH: {e}")
    except OSError as e:
        raise HTTPException(502, detail=f"No se pudo conectar al servidor Squid: {e}")
    finally:
        client.close()
        _lock.release()
    return {"ok": code == 0, "exit_code": code, "salida": salida.strip()[-1500:]}
