#!/usr/bin/env bash
# LernReaktor (Docker-Variante) – Sicherung von Datenbank und Dateien.
# Wird von deploy/docker/update.sh als /usr/local/sbin/lernreaktor-backup installiert und täglich vom
# systemd-Timer lernreaktor-backup.timer aufgerufen. Manuell: sudo lernreaktor-backup
# Wiederherstellen: deploy/INSTALLATION.md, Abschnitt «Docker-Variante → Sicherung zurückspielen».
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Bitte mit sudo ausführen." >&2; exit 1; }

# Konfiguration: LERNREAKTOR_DOCKER_USER = Benutzer, dem der (rootless) Docker gehört
[[ -f /etc/lernreaktor/docker.env ]] && source /etc/lernreaktor/docker.env
: "${LERNREAKTOR_DOCKER_USER:?in /etc/lernreaktor/docker.env setzen (siehe deploy/INSTALLATION.md)}"
DUID=$(id -u "$LERNREAKTOR_DOCKER_USER")
dk() { runuser -u "$LERNREAKTOR_DOCKER_USER" -- env XDG_RUNTIME_DIR="/run/user/$DUID" \
         DOCKER_HOST="unix:///run/user/$DUID/docker.sock" docker "$@"; }

ZIEL=/var/backups/lernreaktor
BEHALTEN_TAGE=14
STEMPEL=$(date +%Y-%m-%d_%H%M)
umask 077
mkdir -p "$ZIEL"
dk exec lernreaktor-db pg_dump -U lernreaktor -Fc lernreaktor > "$ZIEL/datenbank_$STEMPEL.dump"
dk exec lernreaktor tar -cz -C /data . > "$ZIEL/dateien_$STEMPEL.tar.gz"
# Plausibilität: Dump muss Tabellendaten enthalten
dk exec -i lernreaktor-db pg_restore --list < "$ZIEL/datenbank_$STEMPEL.dump" | grep -q "TABLE DATA public aufgabe" \
  || { echo "Sicherung unvollständig: $ZIEL/datenbank_$STEMPEL.dump" >&2; exit 1; }
find "$ZIEL" -maxdepth 1 -type f \( -name 'datenbank_*.dump' -o -name 'dateien_*.tar.gz' \) -mtime +"$BEHALTEN_TAGE" -delete
echo "Sicherung erstellt: $ZIEL/*_$STEMPEL.*"
