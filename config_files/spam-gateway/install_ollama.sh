#!/bin/bash
# Install Ollama v0.40.22 into /opt/ollama (no systemd enable), verified by sha256.
set -euo pipefail
V=v0.40.22; BASE=https://github.com/ollama/ollama/releases/download/$V
DL=/opt/llm-test/dl            # new, empty directory for the untrusted download
mkdir -p $DL /opt/ollama /var/lib/ollama
id ollama >/dev/null 2>&1 || useradd --system --home-dir /var/lib/ollama --shell /usr/sbin/nologin ollama
chown ollama:ollama /var/lib/ollama
python3 -I - <<PY
import urllib.request, hashlib, re, sys
base, dl = "$BASE", "$DL"
sums = urllib.request.urlopen(base + "/sha256sum.txt", timeout=30).read().decode()
want = {l.split()[1].lstrip("*").removeprefix("./"): l.split()[0] for l in sums.splitlines() if len(l.split()) == 2}["ollama-linux-amd64.tar.zst"]
h = hashlib.sha256(); n = 0
with urllib.request.urlopen(base + "/ollama-linux-amd64.tar.zst", timeout=60) as r, open(dl + "/ollama-linux-amd64.tar.zst", "wb") as f:
    while True:
        b = r.read(1 << 20)
        if not b: break
        f.write(b); h.update(b); n += len(b)
print("downloaded", n // 2**20, "MB; sha256", h.hexdigest(), "expected", want, flush=True)
sys.exit(0 if h.hexdigest() == want else 3)
PY
echo "checksum OK"
zstd -dc $DL/ollama-linux-amd64.tar.zst | tar -x -C /opt/ollama
rm -f $DL/ollama-linux-amd64.tar.zst
ls /opt/ollama /opt/ollama/bin 2>&1 | head
/opt/ollama/bin/ollama --version 2>&1 | tail -1
df -h / | tail -1
echo INSTALL_DONE
