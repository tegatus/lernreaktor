#!/usr/bin/env bash
# LernReaktor (Docker-Variante) aktualisieren: Sicherung, neuester Stand von GitHub, App-Container neu bauen,
# Kontrolle. Die Datenbank (lernreaktor-db) und andere Container bleiben unberührt.
#   sudo /opt/lernreaktor/deploy/update.sh        (erkennt die Docker-Variante und ruft dieses Skript auf)
#   sudo /opt/lernreaktor/deploy/docker/update.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo ausführen." >&2; exit 1; }

DOCKER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$DOCKER_DIR/../.." && pwd)"
[[ -f /etc/lernreaktor/docker.env ]] && source /etc/lernreaktor/docker.env
: "${LERNREAKTOR_DOCKER_USER:?in /etc/lernreaktor/docker.env setzen (siehe deploy/INSTALLATION.md)}"
DUID=$(id -u "$LERNREAKTOR_DOCKER_USER")
dk() { runuser -u "$LERNREAKTOR_DOCKER_USER" -- env XDG_RUNTIME_DIR="/run/user/$DUID" \
         DOCKER_HOST="unix:///run/user/$DUID/docker.sock" docker "$@"; }

cd "$APP_DIR"
echo "==> Sicherung vor dem Update"
install -m 700 "$DOCKER_DIR/backup.sh" /usr/local/sbin/lernreaktor-backup
/usr/local/sbin/lernreaktor-backup

echo "==> Code aktualisieren"
git pull --ff-only
install -m 700 "$DOCKER_DIR/backup.sh" /usr/local/sbin/lernreaktor-backup   # neue Fassung nach dem Pull

echo "==> App-Container neu bauen und starten (neue Tabellen/Spalten werden beim Start automatisch ergänzt)"
dk compose --project-directory "$DOCKER_DIR" -f "$DOCKER_DIR/compose.yaml" up -d --build app

echo "==> Kontrolle"
for _ in $(seq 1 15); do
  if dk exec lernreaktor python -c \
      "import urllib.request as u, sys; sys.exit(u.urlopen('http://127.0.0.1:8000/login', timeout=5).status != 200)" \
      2>/dev/null; then
    echo "LernReaktor läuft. Version: $(git log -1 --format='%h %s')"
    exit 0
  fi
  sleep 2
done
echo "Achtung: die Anmeldeseite antwortet nicht. Protokoll: docker logs --tail 50 lernreaktor (als $LERNREAKTOR_DOCKER_USER)" >&2
exit 1
