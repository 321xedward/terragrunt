#!/usr/bin/env bash
# Instala tflint-ruleset-aws desde releases/download con SHA256 fijado, sin la API de GitHub.
# tflint lo encuentra sin --init. Compatible con bash 3.2 (macOS).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PINS="${ROOT}/.tflint-plugins.sha256"
PLUGIN_DIR="${TFLINT_PLUGIN_DIR:-${HOME}/.tflint.d/plugins}"
REPO="terraform-linters/tflint-ruleset-aws"

die() {
  echo "ERROR: $*" >&2
  exit 1
}

version="$(awk '/plugin "aws"/ { p = 1 } p && /version/ { gsub(/"/, "", $3); print $3; exit }' "${ROOT}/.tflint.hcl")"
[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "versión del plugin aws inválida en .tflint.hcl: '${version}'"

case "$(uname -s)_$(uname -m)" in
  Linux_x86_64) platform="linux_amd64" ;;
  Darwin_arm64) platform="darwin_arm64" ;;
  *) die "plataforma sin hash fijado: $(uname -s)_$(uname -m)" ;;
esac

name="tflint-ruleset-aws_${version}_${platform}.zip"
expected="$(awk -v n="${name}" '$2 == n { print $1 }' "${PINS}")"
[[ "${expected}" =~ ^[0-9a-f]{64}$ ]] || die "sin hash para ${name} en .tflint-plugins.sha256"

dest="${PLUGIN_DIR}/github.com/${REPO}/${version}"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

curl -fsSL --retry 3 -o "${tmp}/${name}" \
  "https://github.com/${REPO}/releases/download/v${version}/tflint-ruleset-aws_${platform}.zip"

if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "${tmp}/${name}" | awk '{ print $1 }')"
else
  actual="$(shasum -a 256 "${tmp}/${name}" | awk '{ print $1 }')"
fi
[[ "${actual}" == "${expected}" ]] || die "checksum de ${name}: esperado ${expected}, obtenido ${actual}"

unzip -q -o "${tmp}/${name}" tflint-ruleset-aws -d "${tmp}/x"
mkdir -p "${dest}"
install -m 0755 "${tmp}/x/tflint-ruleset-aws" "${dest}/tflint-ruleset-aws"
echo "tflint-ruleset-aws ${version} (${platform}) verificado en ${dest}" >&2
