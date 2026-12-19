#!/usr/bin/env bash
# Uso: ci.sh <validate|plan|apply|bootstrap|guard|units|toolchain <tools>|destroy-guard <dir>|ingress-policy <dir>|scan <dir>>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_BASE="${ROOT}/.tg-out"
SHARED_STATE_BUCKET="iac-state-141226339241-us-east-1-an"
# Prefijo mínimo de cualquier CIDR de ingress: dos /1 también cubren todo internet.
MIN_INGRESS_PREFIX=16
# Contrato con el repo de la app.
APP_REPOSITORY="tglab-hola"
APP_CONTAINER="hola"
# Único ambiente que TG_LAB_MODE=destroy destruye; shared conserva el ECR.
DESTROY_ENV="dev"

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
  case "${TG_ENV:-}" in shared | dev | stage | prod) ;; *) die "TG_ENV inválido: '${TG_ENV:-}'" ;; esac
  case "${TG_REGION:-}" in us-east-1 | us-west-2) ;; *) die "TG_REGION inválido: '${TG_REGION:-}'" ;; esac
  case "${TG_LAB_MODE:-}" in saved-plan | first-deploy | destroy) ;; *) die "TG_LAB_MODE inválido: '${TG_LAB_MODE:-}'" ;; esac
  case "${TG_LAB_ALLOW_DESTROY:-}" in true | false) ;; *) die "TG_LAB_ALLOW_DESTROY inválido: '${TG_LAB_ALLOW_DESTROY:-}'" ;; esac
  [[ "${TG_LAB_EXCLUDE:-}" =~ ^(none|[a-z0-9-]+(,[a-z0-9-]+)*)$ ]] ||
    die "TG_LAB_EXCLUDE inválido: '${TG_LAB_EXCLUDE:-}' (none o units separadas por coma)"
  if [[ "${TG_LAB_MODE}" == "destroy" ]]; then
    [[ "${TG_LAB_ALLOW_DESTROY}" == "true" ]] || die "TG_LAB_MODE=destroy exige TG_LAB_ALLOW_DESTROY=true"
    # Destruir un subconjunto dejaría units con dependencias borradas.
    [[ "${TG_LAB_EXCLUDE}" == "none" ]] || die "TG_LAB_MODE=destroy exige TG_LAB_EXCLUDE=none"
  fi

  # dev, stage y prod: un stack por ambiente con un stack anidado por región, generado en cada build.
  # shared: carpeta por región con las units generadas commiteadas.
  ENV_DIR="${ROOT}/live/${TG_ENV}"
  STACK_LABEL="${TG_ENV}/${TG_REGION}"
  PLAN_DIR="${OUT_BASE}/${TG_ENV}/${TG_REGION}"
  if [[ -f "${ENV_DIR}/terragrunt.stack.hcl" ]]; then
    NESTED=true
    STACK_DIR="${ENV_DIR}/.terragrunt-stack/${TG_REGION}"
  else
    NESTED=false
    STACK_DIR="${ENV_DIR}/${TG_REGION}"
    [[ -d "${STACK_DIR}" ]] || die "no existe ${STACK_DIR}"
  fi
}

require_stack_dir() {
  [[ -d "${STACK_DIR}" ]] || die "no existe ${STACK_DIR#"${ROOT}/"}: falta terragrunt stack generate"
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

# Genera el stack de la región y lo verifica. En dev, stage y prod lo generado no se versiona: se exige que
# generar no toque nada versionado y que todo venga de versiones exactas. Deja STACK_DIGEST para que el
# apply compruebe que regeneró exactamente lo que se planeó (un tag movido cambiaría el contenido).
generate_stack() {
  [[ -d "${ROOT}/.git" ]] || die "el artefacto fuente no trae .git"
  git -C "${ROOT}" config core.fileMode false
  local dirty
  if ${NESTED}; then
    dirty="$(git -C "${ROOT}" status --porcelain -- live/ stacks/ units/)"
    [[ -z "${dirty}" ]] || die "cambios sin commitear antes de stack generate:"$'\n'"${dirty}"
    check_catalog_ref
    log "stack generate de live/${TG_ENV}"
    rm -rf "${ENV_DIR}/.terragrunt-stack"
    terragrunt stack generate --working-dir "${ENV_DIR}"
    dirty="$(git -C "${ROOT}" status --porcelain -- live/ stacks/ units/)"
    [[ -z "${dirty}" ]] || die "stack generate tocó archivos versionados:"$'\n'"${dirty}"
    require_stack_dir
    check_generated
  else
    log "drift de las units generadas en live/${TG_ENV}/${TG_REGION}"
    terragrunt stack generate --working-dir "${STACK_DIR}"
    git -C "${ROOT}" diff --exit-code -- live/ || die "las units generadas difieren de las commiteadas"
    dirty="$(git -C "${ROOT}" status --porcelain -- live/)"
    [[ -z "${dirty}" ]] || die "archivos sin commitear tras stack generate:"$'\n'"${dirty}"
  fi
  STACK_DIGEST="$(stack_digest)"
  log "huella del stack generado: ${STACK_DIGEST}"
  # Los run --all posteriores usan lo ya verificado, sin regenerar.
  export TG_NO_STACK_GENERATE=true
}

# El stack del ambiente fija un solo tag del catálogo para la plantilla y para sus units.
check_catalog_ref() {
  local f="${ENV_DIR}/terragrunt.stack.hcl" ref
  ref="$(sed -n 's/^[[:space:]]*catalog_ref[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${f}")"
  [[ "${ref}" =~ ^units/v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    die "catalog_ref de live/${TG_ENV}/terragrunt.stack.hcl debe ser un tag units/vX.Y.Z exacto (vale '${ref}')"
  CATALOG_REF="${ref}"
  log "catálogo: ${CATALOG_REF}"
}

# Cada unit generada trae su lock file y un source fijado a un tag o a una versión exacta.
check_generated() {
  local u src bad="" values_ref
  values_ref="$(sed -n 's/^[[:space:]]*catalog_ref[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${STACK_DIR}/terragrunt.values.hcl")"
  [[ "${values_ref}" == "${CATALOG_REF}" ]] ||
    bad+="${STACK_LABEL}: catalog_ref de los values '${values_ref}' distinto de '${CATALOG_REF}'"$'\n'
  log "units generadas en ${STACK_LABEL} (unit | source)"
  for u in "${STACK_DIR}"/*/; do
    u="${u%/}"
    [[ -f "${u}/terragrunt.hcl" ]] || continue
    [[ -f "${u}/.terraform.lock.hcl" ]] || bad+="$(basename "${u}"): sin .terraform.lock.hcl"$'\n'
    src="$(sed -n 's/^[[:space:]]*source[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${u}/terragrunt.hcl")"
    printf '%s | %s\n' "$(basename "${u}")" "${src}" >&2
    if [[ ! "${src}" =~ ^tfr:///[a-z0-9/_-]+\?version=[0-9]+\.[0-9]+\.[0-9]+$ &&
      ! "${src}" =~ ^git::https://github\.com/321xedward/terragrunt\.git//[a-z0-9/_-]+\?ref=(units|modules/[a-z0-9-]+)/v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      bad+="$(basename "${u}"): source sin versión exacta: '${src}'"$'\n'
    fi
  done
  [[ -z "${bad}" ]] || die "stack generado inválido:"$'\n'"${bad}"
}

# Hash de los archivos del stack generado (sin cachés ni manifests de Terragrunt).
stack_digest() {
  (cd "${STACK_DIR}" &&
    find . -type f ! -path '*/.terragrunt-cache/*' ! -name .terragrunt-stack-manifest -print0 |
    LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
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

# Bucket de state de la región: el mismo valor que reciben las units (values del stack generado,
# o region.hcl en shared).
state_bucket() {
  local f b
  if ${NESTED}; then f="${STACK_DIR}/terragrunt.values.hcl"; else f="${STACK_DIR}/region.hcl"; fi
  b="$(sed -n 's/^[[:space:]]*state_bucket[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${f}" 2>/dev/null)"
  [[ -n "${b}" ]] || die "sin state_bucket en ${f#"${ROOT}/"}"
  echo "${b}"
}

# Recursos gestionados en el state de la unit; 0 si no hay state.
state_resources() {
  local unit="$1" bucket key tmp err n
  bucket="$(state_bucket)" || exit 1
  key="terragrunt-lab/${TG_ENV}/${TG_REGION}/${unit}/terraform.tfstate"
  tmp="$(mktemp)"
  if ! err="$(aws s3api get-object --bucket "${bucket}" --key "${key}" --region "${TG_REGION}" "${tmp}" 2>&1 >/dev/null)"; then
    rm -f "${tmp}"
    if [[ "${err}" == *NoSuchKey* || "${err}" == *"Not Found"* || "${err}" == *"404"* ]]; then
      echo 0
      return 0
    fi
    die "no se pudo leer s3://${bucket}/${key}: ${err}"
  fi
  # Un archivo vacío no hace fallar a jq: sin el chequeo numérico contaría como state sin recursos.
  n="$(jq '[.resources[]? | select(.mode == "managed")] | length' "${tmp}" 2>/dev/null)" || n=""
  rm -f "${tmp}"
  [[ "${n}" =~ ^[0-9]+$ ]] || die "state ilegible: s3://${bucket}/${key}"
  echo "${n}"
}

# Un state sin recursos (p. ej. tras un destroy) cuenta como no desplegado.
has_state() {
  local n
  n="$(state_resources "$1")" || exit 1
  [[ "${n}" -gt 0 ]]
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
      echo "AVISO: la unit '${e}' no existe en ${STACK_LABEL}; se ignora" >&2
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
  local u deployed=false missing=() stack="${STACK_LABEL}"
  for u in "${UNITS[@]}"; do
    if [[ "${STATE[${u}]}" == 1 ]]; then deployed=true; else missing+=("${u}"); fi
  done
  ${deployed} || die "${stack} no está desplegado: usa TG_LAB_MODE=first-deploy"
  die "${stack} está desplegado a medias (sin state: ${missing[*]}; las necesitan: ${DEFERRED[*]}): usa TG_LAB_MODE=first-deploy"
}

has_unit() {
  local u
  for u in "${UNITS[@]}"; do [[ "${u}" == "$1" ]] && return 0; done
  return 1
}

# Orden de destroy de las units dadas según DEPS: primero aquellas de las que ninguna otra depende,
# alfabético dentro de cada nivel. Salida: una línea con las units separadas por espacio.
destroy_order() {
  local left=("$@") order=() level next u v d ds blocked
  while [[ ${#left[@]} -gt 0 ]]; do
    level=()
    next=()
    for u in "${left[@]}"; do
      blocked=false
      for v in "${left[@]}"; do
        [[ "${v}" != "${u}" && "${DEPS[${v}]}" != "-" ]] || continue
        IFS=',' read -r -a ds <<<"${DEPS[${v}]}"
        for d in "${ds[@]}"; do [[ "${d}" != "${u}" ]] || blocked=true; done
      done
      if ${blocked}; then next+=("${u}"); else level+=("${u}"); fi
    done
    [[ ${#level[@]} -gt 0 ]] || die "ciclo de dependencias entre: ${left[*]}"
    mapfile -t level < <(printf '%s\n' "${level[@]}" | LC_ALL=C sort)
    order+=("${level[@]}")
    left=("${next[@]}")
  done
  echo "${order[*]}"
}

account_id() {
  local f="${ROOT}/live/${TG_ENV}/account.hcl" a
  a="$(sed -n 's/^[[:space:]]*account_id[[:space:]]*=[[:space:]]*"\([0-9]\{12\}\)".*/\1/p' "${f}")"
  [[ -n "${a}" ]] || die "sin account_id en ${f}"
  echo "${a}"
}

app_repo_uri() { echo "$(account_id).dkr.ecr.${TG_REGION}.amazonaws.com/${APP_REPOSITORY}"; }

# Imagen (por digest) del contenedor de la app en el servicio ACTIVE; no imprime nada si no hay servicio.
running_app_image() {
  local short cluster service td image repo digest
  short="$(state_region_short)"
  cluster="tglab-${TG_ENV}-${short}-ecs"
  service="tglab-${TG_ENV}-${short}-hola"
  if ! td="$(aws ecs describe-services --region "${TG_REGION}" --cluster "${cluster}" --services "${service}" \
    --query "services[?status=='ACTIVE'].taskDefinition | [0]" --output text 2>&1)"; then
    [[ "${td}" == *ClusterNotFoundException* ]] && return 0
    die "no se pudo describir el servicio ${service}: ${td}"
  fi
  [[ -n "${td}" && "${td}" != "None" ]] || return 0

  image="$(aws ecs describe-task-definition --region "${TG_REGION}" --task-definition "${td}" \
    --query "taskDefinition.containerDefinitions[?name=='${APP_CONTAINER}'].image | [0]" --output text)" ||
    die "no se pudo leer la task definition ${td}"
  repo="$(app_repo_uri)"
  if [[ "${image}" == "${repo}@sha256:"* && "${image#"${repo}@"}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "${image}"
    return 0
  fi
  if [[ "${image}" == "${repo}:"* ]]; then
    digest="$(aws ecr describe-images --region "${TG_REGION}" --repository-name "${APP_REPOSITORY}" \
      --image-ids "imageTag=${image#"${repo}:"}" --query 'imageDetails[0].imageDigest' --output text)" ||
      die "no se pudo resolver el digest de ${image}"
    [[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || die "digest inválido para ${image}: '${digest}'"
    echo "${repo}@${digest}"
    return 0
  fi
  die "imagen en ejecución fuera del contrato en ${service}: '${image}' (se espera ${repo}@sha256:... o ${repo}:<tag>)"
}

# Último digest subido al repo de la región; falla si no hay repo o no hay imágenes.
latest_app_image() {
  local out
  if ! out="$(aws ecr describe-images --region "${TG_REGION}" --repository-name "${APP_REPOSITORY}" \
    --filter tagStatus=TAGGED --query 'sort_by(imageDetails, &imagePushedAt)[-1].imageDigest' --output text 2>&1)"; then
    [[ "${out}" == *RepositoryNotFoundException* ]] &&
      die "no existe el repo ${APP_REPOSITORY} en ${TG_REGION}: aplica primero el stack shared"
    die "no se pudo listar ${APP_REPOSITORY} en ${TG_REGION}: ${out}"
  fi
  [[ -n "${out}" && "${out}" != "None" ]] ||
    die "${APP_REPOSITORY} en ${TG_REGION} no tiene imágenes: haz push de una imagen primero"
  [[ "${out}" =~ ^sha256:[0-9a-f]{64}$ ]] || die "digest inválido en ${APP_REPOSITORY}: '${out}'"
  echo "$(app_repo_uri)@${out}"
}

# La imagen es de la app: se planea con la que corre, o con el último digest si el servicio no existe.
resolve_app_image() {
  local img
  img="$(running_app_image)"
  if [[ -n "${img}" ]]; then
    log "imagen de la app (la que corre): ${img}"
  else
    img="$(latest_app_image)"
    log "imagen de la app (sin servicio; último digest de ECR): ${img}"
  fi
  export TG_LAB_APP_IMAGE="${img}"
}

positive_filters() {
  local u
  for u in "$@"; do printf -- '--filter\n%s\n' "${u}"; done
}

# Define PLANS con los tfplan.json del directorio. Si find falla se aborta: una guardia sin planes no debe pasar.
plan_files() {
  local out
  out="$(find "$1" -name tfplan.json | sort)" || die "no se pudieron listar los planes de $1"
  PLANS=()
  [[ -z "${out}" ]] || mapfile -t PLANS <<<"${out}"
}

summary() {
  log "resumen del plan"
  local f
  plan_files "$1"
  for f in "${PLANS[@]}"; do
    jq -r --arg u "$(basename "$(dirname "${f}")")" '
      [.resource_changes[]?.change.actions] as $a
      | "\($u): create=\([$a[] | select(index("create"))] | length)"
        + " update=\([$a[] | select(. == ["update"])] | length)"
        + " delete=\([$a[] | select(index("delete"))] | length)"' "${f}"
  done
}

# Falla si algún plan trae acciones delete (incluye reemplazos) y TG_LAB_ALLOW_DESTROY != true.
# Excepción: una revisión de task definition con skip_destroy se reemplaza sin desregistrar la anterior.
destroy_guard() {
  local dir="$1" f found="" revisions=""
  local revision='.type == "aws_ecs_task_definition" and .change.actions == ["create","delete"]
    and .change.before.skip_destroy == true and .change.after.skip_destroy == true'
  plan_files "${dir}"
  for f in "${PLANS[@]}"; do
    found+="$(jq -r --arg u "$(basename "$(dirname "${f}")")" '
      .resource_changes[]? | select(.change.actions | index("delete")) | select(('"${revision}"') | not)
      | "\($u) | \(.address) | \(.change.actions | join(","))"' "${f}")"
    [[ -z "${found}" || "${found}" == *$'\n' ]] || found+=$'\n'
    revisions+="$(jq -r --arg u "$(basename "$(dirname "${f}")")" '
      .resource_changes[]? | select('"${revision}"') | "\($u) | \(.address)"' "${f}")"
    [[ -z "${revisions}" || "${revisions}" == *$'\n' ]] || revisions+=$'\n'
  done
  [[ -z "${revisions}" ]] ||
    printf '\nAVISO: revisiones de task definition reemplazadas (skip_destroy: la anterior no se desregistra)\n%s' "${revisions}" >&2
  [[ -n "${found}" ]] || {
    log "guardia de destroy: sin acciones delete"
    return 0
  }
  printf '\nunit | address | actions\n%s' "${found}" >&2
  [[ "${TG_LAB_ALLOW_DESTROY:-false}" == "true" ]] ||
    die "el plan trae acciones delete y TG_LAB_ALLOW_DESTROY no es \"true\""
  log "AVISO: acciones delete permitidas por TG_LAB_ALLOW_DESTROY=true"
}

# Modo destroy: un plan solo puede borrar. Se toleran no-op y lecturas de data sources.
destroy_only() {
  local f found=""
  plan_files "$1"
  [[ ${#PLANS[@]} -gt 0 ]] || die "no hay planes en $1"
  for f in "${PLANS[@]}"; do
    found+="$(jq -r --arg u "$(basename "$(dirname "${f}")")" '
      .resource_changes[]?
      | select(.change.actions != ["delete"] and .change.actions != ["no-op"]
          and (.mode != "data" or .change.actions != ["read"]))
      | "\($u) | \(.address) | \(.change.actions | join(","))"' "${f}")"
    [[ -z "${found}" || "${found}" == *$'\n' ]] || found+=$'\n'
  done
  [[ -n "${found}" ]] || {
    log "modo destroy: los planes solo borran"
    return 0
  }
  printf '\nunit | address | actions\n%s' "${found}" >&2
  die "modo destroy: hay planes con acciones distintas de delete"
}

# Lista completa de lo que borra cada plan; falla si una unit planeada no borra nada.
destroy_report() {
  local f u n total=0
  plan_files "$1"
  log "se borra (unit | address | id)"
  for f in "${PLANS[@]}"; do
    u="$(basename "$(dirname "${f}")")"
    jq -r --arg u "${u}" '
      .resource_changes[]? | select(.change.actions == ["delete"])
      | (.change.before // {}) as $b
      | "\($u) | \(.address) | \($b.arn // $b.id // $b.name // "-")"
        + (if .type == "aws_ecs_task_definition" and $b.skip_destroy == true
           then " | skip_destroy: sale del state y la revisión queda ACTIVE" else "" end)' "${f}" >&2
    n="$(jq '[.resource_changes[]? | select(.change.actions == ["delete"])] | length' "${f}")"
    [[ "${n}" -gt 0 ]] || die "${u}: el plan de destroy no borra nada"
    echo "${u}: ${n} recursos" >&2
    total=$((total + n))
  done
  log "total: ${total} recursos en ${#PLANS[@]} units"
}

# Falla si algún plan crea o actualiza un ingress (SG o NACL) desde un CIDR más amplio que MIN_INGRESS_PREFIX.
ingress_policy() {
  local dir="$1" f found=""
  plan_files "${dir}"
  for f in "${PLANS[@]}"; do
    found+="$(jq -r --arg u "$(basename "$(dirname "${f}")")" --argjson min "${MIN_INGRESS_PREFIX}" '
      def wide: type == "string" and . != "" and ((split("/")[1] // "0") | tonumber) < $min;
      .resource_changes[]? | select(.change.actions | (index("create") or index("update")))
      | .type as $t | .address as $a | (.change.after // {}) as $x
      | if $t == "aws_vpc_security_group_ingress_rule" then [$x.cidr_ipv4, $x.cidr_ipv6]
        elif $t == "aws_security_group_rule" and $x.type == "ingress" then ($x.cidr_blocks // []) + ($x.ipv6_cidr_blocks // [])
        elif $t == "aws_security_group" or $t == "aws_default_security_group" then
          [($x.ingress // [])[] | (.cidr_blocks // [])[], (.ipv6_cidr_blocks // [])[]]
        elif $t == "aws_network_acl_rule" and ($x.egress | not) and $x.rule_action == "allow" then
          [$x.cidr_block, $x.ipv6_cidr_block]
        elif $t == "aws_network_acl" or $t == "aws_default_network_acl" then
          [($x.ingress // [])[] | select(.action == "allow") | .cidr_block, .ipv6_cidr_block]
        else [] end
      | .[] | select(wide) | "\($u) | \($a) | \(.)"' "${f}")"
    [[ -z "${found}" || "${found}" == *$'\n' ]] || found+=$'\n'
  done
  [[ -n "${found}" ]] || {
    log "política de ingress: ningún CIDR más amplio que /${MIN_INGRESS_PREFIX}"
    return 0
  }
  printf '\nunit | address | cidr\n%s' "${found}" >&2
  die "el plan abre ingress a CIDRs más amplios que /${MIN_INGRESS_PREFIX}"
}

scan() {
  local dir="$1" ignorefile="${ROOT}/trivy/ignore-${TG_ENV}.yaml" f failed=()
  [[ -f "${ignorefile}" ]] || die "no existe ${ignorefile}"
  log "trivy (HIGH,CRITICAL) con $(basename "${ignorefile}")"
  plan_files "${dir}"
  for f in "${PLANS[@]}"; do
    echo "--- ${f#"${ROOT}/"}" >&2
    trivy config --quiet --skip-check-update --skip-version-check --cache-dir "${TMPDIR:-/tmp}/trivy-cache" \
      --severity HIGH,CRITICAL --exit-code 1 --ignorefile "${ignorefile}" "${f}" ||
      failed+=("$(basename "$(dirname "${f}")")")
  done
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
TG_LAB_APP_IMAGE=${TG_LAB_APP_IMAGE}
PLANNED_UNITS=$2
DEFERRED_UNITS=$3
DESTROY_ORDER=${4:-}
SKIPPED=${5:-}
STACK_DIGEST=${STACK_DIGEST:-}
EOF
  log "manifest"
  cat "${PLAN_DIR}/manifest" >&2
}

manifest_get() { sed -n "s/^$1=//p" "${PLAN_DIR}/manifest"; }

cmd_plan() {
  guard_stack
  if [[ "${TG_LAB_MODE}" == "destroy" ]]; then
    plan_destroy
    return
  fi
  toolchain terraform terragrunt trivy
  generate_stack
  resolve_units

  local sha targets=()
  sha="$(source_sha)"
  rm -rf "${PLAN_DIR}"
  mkdir -p "${PLAN_DIR}"

  classify_units
  local u stateless=0
  for u in "${UNITS[@]}"; do [[ "${STATE[${u}]}" == 1 ]] || stateless=$((stateless + 1)); done

  # Una ejecución first-deploy recorre todos los ambientes; los ya desplegados se planean como saved-plan.
  if [[ "${TG_LAB_MODE}" == "first-deploy" && ${stateless} -gt 0 ]]; then
    log "se planean: ${PLANNED[*]:-ninguna}"
    log "se crean en el apply sin plan previo: ${DEFERRED[*]:-ninguna}"
    [[ ${#PLANNED[@]} -gt 0 ]] || die "no hay units planeables"
    mapfile -t targets < <(positive_filters "${PLANNED[@]}")
  else
    [[ "${TG_LAB_MODE}" == "saved-plan" ]] || log "ambiente ya desplegado: plan normal"
    check_saved_plan
    targets=("${FILTERS[@]}")
  fi

  export TG_LAB_APP_IMAGE=none
  if has_unit ecs-service; then resolve_app_image; fi

  log "terragrunt plan"
  terragrunt run --all --working-dir "${STACK_DIR}" "${targets[@]}" \
    --out-dir "${PLAN_DIR}" --json-out-dir "${PLAN_DIR}" -- plan -input=false

  summary "${PLAN_DIR}"
  ingress_policy "${PLAN_DIR}"
  destroy_guard "${PLAN_DIR}"
  scan "${PLAN_DIR}"
  write_manifest "${sha}" "${PLANNED[*]}" "${DEFERRED[*]}"
}

# Planea el destroy de las units con recursos. Fuera de DESTROY_ENV no hace nada y deja un manifest
# para que el artefacto no quede vacío y el apply sepa que se omitió.
plan_destroy() {
  local sha
  rm -rf "${PLAN_DIR}"
  mkdir -p "${PLAN_DIR}"
  export TG_LAB_APP_IMAGE=none

  if [[ "${TG_ENV}" != "${DESTROY_ENV}" ]]; then
    sha="$(source_sha)"
    write_manifest "${sha}" "" "" "" destroy
    log "${TG_ENV}/${TG_REGION}: omitido en modo destroy"
    return 0
  fi

  toolchain terraform terragrunt
  generate_stack
  resolve_units
  sha="$(source_sha)"

  # Las units ya vacías (un destroy anterior que falló a medias) se omiten: sus dependencias
  # pueden no tener outputs.
  declare -gA STATE=()
  PLANNED=()
  local u d ds n empty=() order targets=()
  for u in "${UNITS[@]}"; do
    n="$(state_resources "${u}")" || exit 1
    if [[ "${n}" -gt 0 ]]; then
      STATE["${u}"]=1
      PLANNED+=("${u}")
    else
      STATE["${u}"]=0
      empty+=("${u}")
    fi
  done
  [[ ${#empty[@]} -eq 0 ]] || log "units ya vacías, se omiten: ${empty[*]}"
  for u in "${PLANNED[@]}"; do
    [[ "${DEPS[${u}]}" != "-" ]] || continue
    IFS=',' read -r -a ds <<<"${DEPS[${u}]}"
    for d in "${ds[@]}"; do
      [[ "${STATE[${d}]:-0}" == 1 ]] || die "'${u}' tiene recursos pero su dependencia '${d}' está vacía: revisar a mano"
    done
  done

  if [[ ${#PLANNED[@]} -eq 0 ]]; then
    log "${STACK_LABEL}: nada que destruir"
    write_manifest "${sha}" "" ""
    return 0
  fi

  order="$(destroy_order "${PLANNED[@]}")" || exit 1
  log "orden de destroy: ${order// / -> }"
  if [[ " ${PLANNED[*]} " == *" ecs-service "* ]]; then resolve_app_image; fi

  mapfile -t targets < <(positive_filters "${PLANNED[@]}")
  log "terragrunt plan -destroy"
  terragrunt run --all --working-dir "${STACK_DIR}" "${targets[@]}" \
    --out-dir "${PLAN_DIR}" --json-out-dir "${PLAN_DIR}" -- plan -destroy -input=false

  summary "${PLAN_DIR}"
  destroy_only "${PLAN_DIR}"
  destroy_report "${PLAN_DIR}"
  destroy_guard "${PLAN_DIR}"
  write_manifest "${sha}" "${PLANNED[*]}" "" "${order}"
}

# Copia los planes del artefacto y verifica que sean de este commit y de estas variables.
load_plans() {
  local src="$1" sha k
  rm -rf "${PLAN_DIR}"
  mkdir -p "$(dirname "${PLAN_DIR}")"
  cp -R "${src}/.tg-out/${TG_ENV}/${TG_REGION}" "${PLAN_DIR}"
  sha="$(source_sha)"
  [[ "$(manifest_get SOURCE_SHA)" == "${sha}" ]] || die "el plan es de otro commit"
  for k in TG_ENV TG_REGION TG_LAB_MODE TG_LAB_EXCLUDE TG_LAB_ALLOW_DESTROY; do
    [[ "$(manifest_get "${k}")" == "${!k}" ]] || die "${k} difiere entre plan y apply"
  done
  [[ "$(manifest_get STACK_DIGEST)" == "${STACK_DIGEST:-}" ]] ||
    die "el stack generado difiere del planeado ($(manifest_get STACK_DIGEST) -> ${STACK_DIGEST:-}): replanear"
}

# Terragrunt ordena run --all por la línea de comandos: un apply de planes -destroy guardados correría
# en orden directo (vpc primero). Por eso se aplica unit por unit en el orden inverso aprobado.
apply_destroy() {
  local src="$1" planned=() ord=() present expected order u f

  if [[ "${TG_ENV}" != "${DESTROY_ENV}" ]]; then
    load_plans "${src}"
    [[ "$(manifest_get SKIPPED)" == "destroy" ]] || die "el plan de ${TG_ENV} no se omitió en modo destroy"
    plan_files "${PLAN_DIR}"
    [[ ${#PLANS[@]} -eq 0 ]] || die "${TG_ENV} trae planes en modo destroy"
    log "${TG_ENV}/${TG_REGION}: omitido en modo destroy"
    return 0
  fi

  toolchain terraform terragrunt
  generate_stack
  load_plans "${src}"
  [[ -z "$(manifest_get SKIPPED)" ]] || die "el manifest de ${TG_ENV} viene marcado como omitido"

  read -r -a planned <<<"$(manifest_get PLANNED_UNITS)"
  plan_files "${PLAN_DIR}"
  if [[ ${#planned[@]} -eq 0 ]]; then
    [[ ${#PLANS[@]} -eq 0 ]] || die "el manifest no planea units pero el artefacto trae planes"
    log "${STACK_LABEL}: nada que destruir"
    return 0
  fi

  check_app_image
  destroy_only "${PLAN_DIR}"
  destroy_guard "${PLAN_DIR}"

  present="$(for f in "${PLANS[@]}"; do basename "$(dirname "${f}")"; done | LC_ALL=C sort | paste -sd' ' -)"
  expected="$(printf '%s\n' "${planned[@]}" | LC_ALL=C sort | paste -sd' ' -)"
  [[ "${present}" == "${expected}" ]] || die "planes (${present}) distintos de PLANNED_UNITS (${expected})"

  resolve_units
  order="$(destroy_order "${planned[@]}")" || exit 1
  [[ "${order}" == "$(manifest_get DESTROY_ORDER)" ]] ||
    die "el orden de destroy ($(manifest_get DESTROY_ORDER)) no coincide con el grafo actual (${order})"
  log "orden de destroy: ${order// / -> }"

  read -r -a ord <<<"${order}"
  for u in "${ord[@]}"; do
    [[ -f "${PLAN_DIR}/${u}/tfplan.tfplan" ]] || die "falta el plan guardado de ${u}"
    log "terragrunt apply del plan de destroy: ${u}"
    terragrunt run --all --working-dir "${STACK_DIR}" --filter "${u}" --out-dir "${PLAN_DIR}" -- apply -input=false
  done
}

cmd_apply() {
  guard_stack
  [[ "${PLAN_ARTIFACT:-}" == "plan_${TG_ENV}_$(state_region_short)" ]] ||
    die "PLAN_ARTIFACT inesperado: '${PLAN_ARTIFACT:-}'"
  local src_var="CODEBUILD_SRC_DIR_${PLAN_ARTIFACT}" src
  src="${!src_var:-}"
  [[ -d "${src}/.tg-out/${TG_ENV}/${TG_REGION}" ]] || die "el artefacto ${PLAN_ARTIFACT} no trae los planes"

  if [[ "${TG_LAB_MODE}" == "destroy" ]]; then
    apply_destroy "${src}"
    return
  fi

  toolchain terraform terragrunt
  generate_stack
  load_plans "${src}"
  check_app_image
  ingress_policy "${PLAN_DIR}"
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

# El apply usa la imagen del plan; si la app desplegó entre plan y apply, ese plan la revertiría.
check_app_image() {
  local planned running
  planned="$(manifest_get TG_LAB_APP_IMAGE)"
  [[ -n "${planned}" ]] || die "el manifest no trae TG_LAB_APP_IMAGE"
  export TG_LAB_APP_IMAGE="${planned}"
  [[ "${planned}" != "none" ]] || return 0
  running="$(running_app_image)"
  [[ -z "${running}" || "${running}" == "${planned}" ]] ||
    die "la imagen en ejecución cambió desde el plan (${planned} -> ${running}): replanear"
  log "imagen de la app: ${planned}"
}

state_region_short() {
  case "${TG_REGION}" in us-east-1) echo use1 ;; us-west-2) echo usw2 ;; esac
}

# Crea el bucket de state de us-west-2. Nunca toca us-east-1. Todos los ambientes comparten ese bucket;
# se crea desde la unit de shared, la única de us-west-2 que no hay que generar.
cmd_bootstrap() {
  guard_common
  toolchain terraform terragrunt
  local f="${ROOT}/live/shared/us-west-2/region.hcl" unit="${ROOT}/live/shared/us-west-2/ecr" env region bucket b
  region="$(sed -n 's/^[[:space:]]*aws_region[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${f}")"
  [[ "${region}" == "us-west-2" ]] || die "live/shared/us-west-2/region.hcl declara aws_region='${region}'"
  bucket="$(sed -n 's/^[[:space:]]*state_bucket[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${f}")"
  [[ "${bucket}" != "${SHARED_STATE_BUCKET}" ]] || die "bootstrap contra el bucket compartido"
  [[ "${bucket}" =~ ^iac-poc-tglab-tfstate-[0-9]{12}-us-west-2$ ]] || die "bucket inesperado: '${bucket}'"
  for env in dev stage prod; do
    b="$(sed -n 's/^[[:space:]]*us-west-2[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "${ROOT}/live/${env}/account.hcl")"
    [[ "${b}" == "${bucket}" ]] || die "live/${env}/account.hcl usa '${b}' en us-west-2; se espera ${bucket}"
  done
  [[ -f "${unit}/terragrunt.hcl" ]] || die "no existe ${unit#"${ROOT}/"}"
  log "backend bootstrap: ${bucket} (desde live/shared/us-west-2/ecr)"
  terragrunt backend bootstrap --working-dir "${unit}"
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
      require_stack_dir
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
    ingress-policy) ingress_policy "${1:?directorio}" ;;
    scan)
      guard_stack
      scan "${1:?directorio}"
      ;;
    *) die "uso: ci.sh <validate|plan|apply|bootstrap|guard|units|toolchain <tools>|destroy-guard <dir>|ingress-policy <dir>|scan <dir>>" ;;
  esac
}

main "$@"
