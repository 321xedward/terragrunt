#!/usr/bin/env bash
# Copia con timestamp del state local de cicd/; conserva las últimas 10. Correr tras cada apply.
set -euo pipefail

STATE_DIR="${HOME}/.terragrunt-lab/cicd"
STATE="${STATE_DIR}/terraform.tfstate"
BACKUPS="${STATE_DIR}/backups"
KEEP=10

[[ -s "${STATE}" ]] || {
  echo "ERROR: no existe ${STATE}" >&2
  exit 1
}
mkdir -p "${BACKUPS}"
chmod 700 "${STATE_DIR}" "${BACKUPS}"

dest="${BACKUPS}/terraform.tfstate.$(date -u +%Y%m%dT%H%M%SZ)"
cp -p "${STATE}" "${dest}"
chmod 600 "${dest}"
echo "respaldo: ${dest}"

# Nombres con timestamp UTC: el orden lexicográfico es el cronológico.
find "${BACKUPS}" -maxdepth 1 -name 'terraform.tfstate.*' | sort -r | tail -n +$((KEEP + 1)) | while IFS= read -r old; do
  rm -f -- "${old}"
  echo "eliminado: ${old}"
done
