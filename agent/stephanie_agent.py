#!/usr/bin/env python3
"""Agente de métricas da Stephanie para servidores Linux (Raspberry Pi incluso).

Só usa a biblioteca padrão do Python 3. Serve um JSON em /metrics com CPU,
memória, disco, temperatura e tempo ligado, no formato que o card
"Servidores" da Stephanie entende.

Uso:
    python3 stephanie_agent.py                    # porta 8787, todas as interfaces
    STEPHANIE_PORT=9000 python3 stephanie_agent.py
    STEPHANIE_TOKEN=um-segredo python3 stephanie_agent.py   # exige "Authorization: Bearer um-segredo"
    STEPHANIE_HOST=127.0.0.1 python3 stephanie_agent.py     # só local (use atrás de um proxy)

Na Stephanie: Configurações > Servidores > Métricas = http://SEU_SERVIDOR:8787/metrics
"""

import hmac
import json
import os
import shutil
import socket
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("STEPHANIE_HOST", "0.0.0.0")
PORT = int(os.environ.get("STEPHANIE_PORT", "8787"))
TOKEN = os.environ.get("STEPHANIE_TOKEN", "")


def _cpu_times():
    with open("/proc/stat") as f:
        values = [int(v) for v in f.readline().split()[1:]]
    idle = values[3] + (values[4] if len(values) > 4 else 0)
    return idle, sum(values)


def cpu_percent(interval=0.3):
    i1, t1 = _cpu_times()
    time.sleep(interval)
    i2, t2 = _cpu_times()
    dt = t2 - t1
    return round((dt - (i2 - i1)) / dt * 100, 1) if dt else 0.0


def memory():
    info = {}
    with open("/proc/meminfo") as f:
        for line in f:
            key, value = line.split(":", 1)
            info[key] = int(value.split()[0]) * 1024
    total = info.get("MemTotal", 0)
    return total - info.get("MemAvailable", 0), total


def temperature():
    try:
        with open("/sys/class/thermal/thermal_zone0/temp") as f:
            return round(int(f.read().strip()) / 1000, 1)
    except (OSError, ValueError):
        return None


def uptime():
    with open("/proc/uptime") as f:
        return int(float(f.read().split()[0]))


def metrics():
    mem_used, mem_total = memory()
    disk = shutil.disk_usage("/")
    return {
        "hostname": socket.gethostname(),
        "cpu": cpu_percent(),
        "mem_used": mem_used,
        "mem_total": mem_total,
        "disk_used": disk.used,
        "disk_total": disk.total,
        "temp": temperature(),
        "uptime": uptime(),
    }


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.rstrip("/") not in ("/metrics", ""):
            self.send_error(404)
            return
        if TOKEN:
            sent = self.headers.get("Authorization", "")
            if not hmac.compare_digest(sent, f"Bearer {TOKEN}"):
                self.send_error(401)
                return
        body = json.dumps(metrics()).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    print(f"Stephanie agent em http://{HOST}:{PORT}/metrics" + (" (com token)" if TOKEN else ""))
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
