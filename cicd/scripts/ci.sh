#!/usr/bin/env bash
# Uso: ci.sh <validate|plan|apply|bootstrap|guard|units|toolchain <tools>|destroy-guard <dir>|scan <dir>>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_BASE="${ROOT}/.tg-out"
SHARED_STATE_BUCKET="iac-state-141226339241-us-east-1-an"

log() { printf '\n==> %s\n' "$*" >&2; }
die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

guard_common() {
  local v
  for v in TG_LAB_ALLOW_PLAN_MOCKS TG_LAB_OFFLINE; do
    case "${!v:-false}" in
      false) ;;
      *) die "${v} debe estar sin definir o en \"false\" en CI (vale \"${!v}\")" ;;
    esac
  done
}

guard_stack() {
  guard_common
  case "${TG_ENV:-}" in dev | stage | prod) ;; *) die "TG_ENV inválido: '${TG_ENV:-}'" ;; esac
  case "${TG_REGION:-}" in us-east-1 | us-west-2) ;; *) die "TG_REGION inválido: '${TG_REGION:-}'" ;; esac
  case "${TG_LAB_MODE:-}" in saved-plan | first-deploy) ;; *) die "TG_LAB_MODE inválido: '${TG_LAB_MODE:-}'" ;; esac
  case "${TG_LAB_ALLOW_DESTROY:-}" in true | false) ;; *) die "TG_LAB_ALLOW_DESTROY inválido: '${TG_LAB_ALLOW_DESTROY:-}'" ;; esac
  [[ "${TG_LAB_EXCLUDE:-}" =~ ^(none|[a-z0-9-]+(,[a-z0-9-]+)*)$ ]] ||
    die "TG_LAB_EXCLUDE inválido: '${TG_LAB_EXCLUDE:-}' (none o units separadas por coma)"

  STACK_DIR="${ROOT}/live/${TG_ENV}/${TG_REGION}"
  PLAN_DIR="${OUT_BASE}/${TG_ENV}/${TG_REGION}"
  [[ -d "${STACK_DIR}" ]] || die "no existe ${STACK_DIR}"
}

# Instala solo los tools que pide cada build: menos descargas y menos dependencias externas.
toolchain() {
  [[ $# -gt 0 ]] || die "toolchain: faltan los tools"
  : "${MISE_VERSION:?falta MISE_VERSION}" "${MISE_SHA256:?falta MISE_SHA256}"
  log "mise ${MISE_VERSION}: $*"
  local tmp
  tmp="$(mktemp -d)"
  curl -fsSL --retry 3 -o "${tmp}/mise.tar.gz" \
    "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-x64.tar.gz"
  echo "${MISE_SHA256}  ${tmp}/mise.tar.gz" | sha256sum -c -
  tar -xzf "${tmp}/mise.tar.gz" -C "${tmp}"
  install -m 0755 "${tmp}/mise/bin/mise" /usr/local/bin/mise

  export MISE_TRUSTED_CONFIG_PATHS="${ROOT}" MISE_LOCKED=1 MISE_YES=1
  # tflint consulta su última versión en api.github.com al ejecutarse.
  export TFLINT_DISABLE_VERSION_CHECK=1
  # Cada binario se descarga de la URL del lock y se verifica contra su checksum.
  (cd "${ROOT}" && mise lock --check && mise install --locked "$@")
  PATH="$(cd "${ROOT}" && mise bin-paths "$@" | paste -sd: -):${PATH}"
  export PATH
  local t
  for t in "$@"; do
    case "${t}" in
      terraform) terraform version ;;
      *) "${t}" --version ;;
    esac
  done
}

drift() {
  log "drift de las units generadas en live/${TG_ENV}/${TG_REGION}"
  [[ -d "${ROOT}/.git" ]] || die "el artefacto fuente no trae .git"
  git -C "${ROOT}" config core.fileMode false
  terragrunt stack generate --working-dir "${STACK_DIR}"
  git -C "${ROOT}" diff --exit-code -- live/ || die "las units generadas difieren de las commiteadas"
  local untracked
  untracked="$(git -C "${ROOT}" status --porcelain -- live/)"
  [[ -z "${untracked}" ]] || die "archivos sin commitear tras stack generate:"$'\n'"${untracked}"
}

# Sin "tflint --init": consulta api.github.com y la IP compartida de CodeBuild agota su rate limit.
lint() {
  log "tflint sobre modules/"
  bash "${ROOT}/cicd/scripts/tflint-plugin.sh"
  (cd "${ROOT}/modules" && tflint --recursive --config "${ROOT}/.tflint.hcl" --minimum-failure-severity=error)
}

# Salida: líneas "<unit> <dep1,dep2|->" de las units del stack.
unit_graph() {
  terragrunt find --working-dir "${STACK_DIR}" --json --dependencies |
    jq -r '.[] | select(.type == "unit") | "\(.path) \((.dependencies // []) | if length == 0 then "-" else join(",") end)"'
}

state_bucket() {
  local f="${ROOT}/live/$1/$2/region.hcl" b
  b="$(sed -n 's/^[[:space:]]*state_bucket[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${f}")"
  [[ -n "${b}" ]] || die "sin state_bucket en ${f}"
  echo "${b}"
}

has_state() {
  local unit="$1" bucket key err
  bucket="$(state_bucket "${TG_ENV}" "${TG_REGION}")"
  key="terragrunt-lab/${TG_ENV}/${TG_REGION}/${unit}/terraform.tfstate"
  if err="$(aws s3api head-object --bucket "${bucket}" --key "${key}" --region "${TG_REGION}" 2>&1 >/dev/null)"; then
    return 0
  fi
  [[ "${err}" == *"Not Found"* || "${err}" == *"404"* ]] && return 1
  die "no se pudo consultar s3://${bucket}/${key}: ${err}"
}

# Define UNITS, DEPS[unit] y FILTERS (exclusiones) y valida TG_LAB_EXCLUDE contra el grafo.
resolve_units() {
  declare -gA DEPS=()
  UNITS=()
  FILTERS=()
  local unit deps excluded=() e d
  while read -r unit deps; do
    DEPS["${unit}"]="${deps}"
    UNITS+=("${unit}")
  done < <(unit_graph)
  [[ ${#UNITS[@]} -gt 0 ]] || die "no se encontraron units en ${STACK_DIR}"

  if [[ "${TG_LAB_EXCLUDE}" != "none" ]]; then
    IFS=',' read -r -a excluded <<<"${TG_LAB_EXCLUDE}"
  fi

  local kept=()
  for unit in "${UNITS[@]}"; do
    local skip=false
    for e in "${excluded[@]}"; do [[ "${unit}" == "${e}" ]] && skip=true; done
    ${skip} || kept+=("${unit}")
  done
  for e in "${excluded[@]}"; do
    if [[ -n "${DEPS[${e}]+x}" ]]; then
      FILTERS+=(--filter "!${e}")
    else
      echo "AVISO: la unit '${e}' no existe en live/${TG_ENV}/${TG_REGION}; se ignora" >&2
    fi
  done
  for unit in "${kept[@]}"; do
    [[ "${DEPS[${unit}]}" == "-" ]] && continue
    IFS=',' read -r -a ds <<<"${DEPS[${unit}]}"
    for d in "${ds[@]}"; do
      for e in "${excluded[@]}"; do
        [[ "${d}" == "${e}" ]] && die "'${unit}' depende de '${e}', que está excluida"
      done
    done
  done
  UNITS=("${kept[@]}")
  log "units: ${UNITS[*]}"
}

# first-deploy: planeables = sin dependencias o con todas sus dependencias con state.
classify_units() {
  declare -gA STATE=()
  PLANNED=()
  DEFERRED=()
  local unit d ds ok
  for unit in "${UNITS[@]}"; do
    if has_state "${unit}"; then STATE["${unit}"]=1; else STATE["${unit}"]=0; fi
  done
  for unit in "${UNITS[@]}"; do
    ok=true
    if [[ "${DEPS[${unit}]}" != "-" ]]; then
      IFS=',' read -r -a ds <<<"${DEPS[${unit}]}"
      for d in "${ds[@]}"; do [[ "${STATE[${d}]:-0}" == 1 ]] || ok=false; done
    fi
    if ${ok}; then
      PLANNED+=("${unit}")
    else
      [[ "${STATE[${unit}]}" == 0 ]] || die "'${unit}' tiene state pero alguna dependencia no; revisar a mano"
      DEFERRED+=("${unit}")
    fi
  done
}

# saved-plan necesita que toda dependencia tenga state; si no, Terragrunt falla con un error crudo.
check_saved_plan() {
  [[ ${#DEFERRED[@]} -eq 0 ]] && return 0
  local u deployed=false missing=() stack="live/${TG_ENV}/${TG_REGION}"
  for u in "${UNITS[@]}"; do
    if [[ "${STATE[${u}]}" == 1 ]]; then deployed=true; else missing+=("${u}"); fi
  done
  ${deployed} || die "${stack} no está desplegado: usa TG_LAB_MODE=first-deploy"
  die "${stack} está desplegado a medias (sin state: ${missing[*]}; las necesitan: ${DEFERRED[*]}): usa TG_LAB_MODE=first-deploy"
}

positive_filters() {
  local u
  for u in "$@"; do printf -- '--filter\n%s\n' "${u}"; done
}

summary() {
  log "resumen del plan"
  local f
  while IFS= read -r f; do
    jq -r --arg u "$(basename "$(dirname "${f}")")" '
      [.resource_changes[]?.change.actions] as $a
      | "\($u): create=\([$a[] | select(index("create"))] | length)"
        + " update=\([$a[] | select(. == ["update"])] | length)"
        + " delete=\([$a[] | select(index("delete"))] | length)"' "${f}"
  done < <(find "$1" -name tfplan.json | sort)
}

# Falla si algún plan trae acciones delete (incluye reemplazos) y TG_LAB_ALLOW_DESTROY != true.
destroy_guard() {
  local dir="$1" f found=""
  while IFS= read -r f; do
    found+="$(jq -r --arg u "$(basename "$(dirname "${f}")")" '
      .resource_changes[]? | select(.change.actions | index("delete"))
      | "\($u) | \(.address) | \(.change.actions | join(","))"' "${f}")"
    [[ -z "${found}" || "${found}" == *$'\n' ]] || found+=$'\n'
  done < <(find "${dir}" -name tfplan.json | sort)
  [[ -n "${found}" ]] || {
    log "guardia de destroy: sin acciones delete"
    return 0
  }
  printf '\nunit | address | actions\n%s' "${found}" >&2
  [[ "${TG_LAB_ALLOW_DESTROY:-false}" == "true" ]] ||
    die "el plan trae acciones delete y TG_LAB_ALLOW_DESTROY no es \"true\""
  log "AVISO: acciones delete permitidas por TG_LAB_ALLOW_DESTROY=true"
}

scan() {
  local dir="$1" ignorefile="${ROOT}/trivy/ignore-${TG_ENV}.yaml" f failed=()
  [[ -f "${ignorefile}" ]] || die "no existe ${ignorefile}"
  log "trivy (HIGH,CRITICAL) con $(basename "${ignorefile}")"
  while IFS= read -r f; do
    echo "--- ${f#"${ROOT}/"}" >&2
    trivy config --quiet --skip-check-update --skip-version-check --cache-dir "${TMPDIR:-/tmp}/trivy-cache" \
      --severity HIGH,CRITICAL --exit-code 1 --ignorefile "${ignorefile}" "${f}" ||
      failed+=("$(basename "$(dirname "${f}")")")
  done < <(find "${dir}" -name tfplan.json | sort)
  [[ ${#failed[@]} -eq 0 ]] || die "hallazgos HIGH/CRITICAL sin excepción en: ${failed[*]}"
}

source_sha() {
  local sha
  sha="$(cat "${ROOT}/SOURCE_SHA" 2>/dev/null || true)"
  [[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || die "SOURCE_SHA ausente o inválido"
  [[ "$(git -C "${ROOT}" rev-parse HEAD)" == "${sha}" ]] || die "SOURCE_SHA no coincide con HEAD"
  echo "${sha}"
}

write_manifest() {
  cat >"${PLAN_DIR}/manifest" <<EOF
SOURCE_SHA=$1
TG_ENV=${TG_ENV}
TG_REGION=${TG_REGION}
TG_LAB_MODE=${TG_LAB_MODE}
TG_LAB_EXCLUDE=${TG_LAB_EXCLUDE}
TG_LAB_ALLOW_DESTROY=${TG_LAB_ALLOW_DESTROY}
PLANNED_UNITS=$2
DEFERRED_UNITS=$3
EOF
  log "manifest"
  cat "${PLAN_DIR}/manifest" >&2
}

manifest_get() { sed -n "s/^$1=//p" "${PLAN_DIR}/manifest"; }

cmd_plan() {
  guard_stack
  toolchain terraform terragrunt trivy
  drift
  resolve_units

  local sha targets=()
  sha="$(source_sha)"
  rm -rf "${PLAN_DIR}"
  mkdir -p "${PLAN_DIR}"

  if [[ "${TG_LAB_MODE}" == "first-deploy" ]]; then
    classify_units
    local u stateless=0
    for u in "${UNITS[@]}"; do [[ "${STATE[${u}]}" == 1 ]] || stateless=$((stateless + 1)); done
    [[ ${stateless} -gt 0 ]] || die "todas las units tienen state: usar TG_LAB_MODE=saved-plan"
    log "se planean: ${PLANNED[*]:-ninguna}"
    log "se crean en el apply sin plan previo: ${DEFERRED[*]:-ninguna}"
    [[ ${#PLANNED[@]} -gt 0 ]] || die "no hay units planeables"
    mapfile -t targets < <(positive_filters "${PLANNED[@]}")
  else
    classify_units
    check_saved_plan
    targets=("${FILTERS[@]}")
  fi

  log "terragrunt plan"
  terragrunt run --all --working-dir "${STACK_DIR}" "${targets[@]}" \
    --out-dir "${PLAN_DIR}" --json-out-dir "${PLAN_DIR}" -- plan -input=false

  summary "${PLAN_DIR}"
  destroy_guard "${PLAN_DIR}"
  scan "${PLAN_DIR}"
  write_manifest "${sha}" "${PLANNED[*]}" "${DEFERRED[*]}"
}

cmd_apply() {
  guard_stack
  [[ "${PLAN_ARTIFACT:-}" == "plan_${TG_ENV}_$(state_region_short)" ]] ||
    die "PLAN_ARTIFACT inesperado: '${PLAN_ARTIFACT:-}'"
  local src_var="CODEBUILD_SRC_DIR_${PLAN_ARTIFACT}" src
  src="${!src_var:-}"
  [[ -d "${src}/.tg-out/${TG_ENV}/${TG_REGION}" ]] || die "el artefacto ${PLAN_ARTIFACT} no trae los planes"

  toolchain terraform terragrunt
  drift
  rm -rf "${PLAN_DIR}"
  mkdir -p "$(dirname "${PLAN_DIR}")"
  cp -R "${src}/.tg-out/${TG_ENV}/${TG_REGION}" "${PLAN_DIR}"

  local sha k
  sha="$(source_sha)"
  [[ "$(manifest_get SOURCE_SHA)" == "${sha}" ]] || die "el plan es de otro commit"
  for k in TG_ENV TG_REGION TG_LAB_MODE TG_LAB_EXCLUDE TG_LAB_ALLOW_DESTROY; do
    [[ "$(manifest_get "${k}")" == "${!k}" ]] || die "${k} difiere entre plan y apply"
  done
  destroy_guard "${PLAN_DIR}"

  local planned deferred targets=()
  read -r -a planned <<<"$(manifest_get PLANNED_UNITS)"
  read -r -a deferred <<<"$(manifest_get DEFERRED_UNITS)"

  if [[ "${TG_LAB_MODE}" == "saved-plan" ]]; then
    resolve_units
    log "terragrunt apply (planes guardados)"
    terragrunt run --all --working-dir "${STACK_DIR}" "${FILTERS[@]}" --out-dir "${PLAN_DIR}" -- apply -input=false
    return
  fi

  mapfile -t targets < <(positive_filters "${planned[@]}")
  log "terragrunt apply (planes guardados): ${planned[*]}"
  terragrunt run --all --working-dir "${STACK_DIR}" "${targets[@]}" --out-dir "${PLAN_DIR}" -- apply -input=false

  [[ ${#deferred[@]} -gt 0 ]] || return 0
  local u
  for u in "${deferred[@]}"; do
    ! has_state "${u}" || die "'${u}' ya tiene state: replanear con saved-plan"
  done
  mapfile -t targets < <(positive_filters "${deferred[@]}")
  log "terragrunt apply sin plan previo (solo creación): ${deferred[*]}"
  terragrunt run --all --working-dir "${STACK_DIR}" "${targets[@]}" -- apply -input=false -auto-approve
}

state_region_short() {
  case "${TG_REGION}" in us-east-1) echo use1 ;; us-west-2) echo usw2 ;; esac
}

# Crea el bucket de state de us-west-2. Nunca toca us-east-1.
cmd_bootstrap() {
  guard_common
  toolchain terraform terragrunt
  local env bucket region done_buckets=" "
  for env in dev stage prod; do
    region="$(sed -n 's/^[[:space:]]*aws_region[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${ROOT}/live/${env}/us-west-2/region.hcl")"
    [[ "${region}" == "us-west-2" ]] || die "live/${env}/us-west-2/region.hcl declara aws_region='${region}'"
    bucket="$(state_bucket "${env}" us-west-2)"
    [[ "${bucket}" != "${SHARED_STATE_BUCKET}" ]] || die "bootstrap contra el bucket compartido"
    [[ "${bucket}" =~ ^iac-poc-tglab-tfstate-[0-9]{12}-us-west-2$ ]] || die "bucket inesperado: ${bucket}"
    [[ "${done_buckets}" != *" ${bucket} "* ]] || continue
    log "backend bootstrap: ${bucket} (desde live/${env}/us-west-2/vpc)"
    terragrunt backend bootstrap --working-dir "${ROOT}/live/${env}/us-west-2/vpc"
    done_buckets+="${bucket} "
  done
}

# Lint independiente del ambiente: corre una vez por ejecución, antes del bootstrap.
cmd_validate() {
  guard_common
  toolchain tflint
  lint
}

main() {
  local cmd="${1:-}"
  shift || true
  case "${cmd}" in
    validate) cmd_validate ;;
    plan) cmd_plan ;;
    apply) cmd_apply ;;
    bootstrap) cmd_bootstrap ;;
    guard)
      guard_stack
      echo "guard OK" >&2
      ;;
    units)
      guard_stack
      resolve_units
      printf 'filtros:'
      printf ' %q' "${FILTERS[@]}"
      echo
      classify_units
      [[ "${TG_LAB_MODE}" != "saved-plan" ]] || check_saved_plan
      echo "planeables: ${PLANNED[*]}"
      echo "diferidas: ${DEFERRED[*]}"
      ;;
    toolchain) toolchain "$@" ;;
    destroy-guard) destroy_guard "${1:?directorio}" ;;
    scan)
      guard_stack
      scan "${1:?directorio}"
      ;;
    *) die "uso: ci.sh <validate|plan|apply|bootstrap|guard|units|toolchain <tools>|destroy-guard <dir>|scan <dir>>" ;;
  esac
}

main "$@"
