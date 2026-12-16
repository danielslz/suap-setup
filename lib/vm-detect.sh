#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/vm-detect.sh - Detecção somente leitura da configuração de uma VM.
# Todas as raízes usam o prefixo opcional SUAP_DETECT_ROOT (vazio por padrão).
# Saída: linhas CHAVE<TAB>VALOR<TAB>ARQUIVO_ORIGEM<TAB>secret(0|1)
# Segredos são devolvidos para gravação, mas nunca devem ser impressos sem mask_secret.

_vd_root() { printf '%s' "${SUAP_DETECT_ROOT:-}"; }

# _vd_emit(chave, valor, origem, secret)
_vd_emit() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-0}"
}

# vm_detect_supervisor_dirs(): diretórios de conf do Supervisor existentes.
vm_detect_supervisor_dirs() {
  local r d
  r="$(_vd_root)"
  for d in /etc/supervisor/conf.d /etc/supervisord.d /etc/supervisor.d; do
    [ -d "${r}${d}" ] && echo "${r}${d}"
  done
  return 0
}

# _vd_conf_value(arquivo, chave): primeiro valor de "chave = valor" no programa.
_vd_conf_value() {
  sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*([^;]*[^;[:space:]])[[:space:]]*$/\1/p" "$1" | head -n 1
}

# vm_detect_supervisor(): programas, papel, BASE_DIR e SUAP_DIR.
vm_detect_supervisor() {
  local d f prog cmd dir base="" suapdir="" has_app=0 has_cel=0
  for d in $(vm_detect_supervisor_dirs); do
    for f in "${d}"/*.conf; do
      [ -f "${f}" ] || continue
      prog="$(sed -nE 's/^[[:space:]]*\[program:([A-Za-z0-9_.-]+)\].*/\1/p' "${f}" | head -n 1)"
      [ -n "${prog}" ] || continue
      cmd="$(_vd_conf_value "${f}" command)"
      dir="$(_vd_conf_value "${f}" directory)"
      _vd_emit "SUPERVISOR_PROGRAM" "${prog}" "${f}" 0
      case "${prog}" in
        suap) has_app=1 ;;
        celery_worker | celery_beat | celery_flower) has_cel=1 ;;
      esac
      if [ -z "${base}" ] && [ -n "${cmd}" ]; then
        base="$(dirname "$(dirname "${cmd%% *}")")"
        _vd_emit "BASE_DIR" "${base}" "${f}" 0
      fi
      if [ -z "${suapdir}" ] && [ -n "${dir}" ]; then
        suapdir="${dir%/}"
        _vd_emit "SUAP_DIR" "${suapdir}" "${f}" 0
      fi
    done
  done
  if [ "${has_app}" = 1 ] && [ "${has_cel}" = 1 ]; then
    _vd_emit "SUAP_NODE_ROLE" "app+celery" "supervisor" 0
  elif [ "${has_app}" = 1 ]; then
    _vd_emit "SUAP_NODE_ROLE" "app" "supervisor" 0
  elif [ "${has_cel}" = 1 ]; then
    _vd_emit "SUAP_NODE_ROLE" "celery" "supervisor" 0
  fi
  return 0
}

# _vd_default(arquivo, VAR): valor padrão em linhas não comentadas do tipo
#   X=${VAR:-valor}  ou  : "${VAR:=valor}"   (aspas opcionais em volta do valor)
_vd_default() {
  grep -vE '^[[:space:]]*#' "$1" 2> /dev/null \
    | sed -nE "s/.*\\\$\{$2:[-=][\"']?([^\"'}]+)[\"']?\}.*/\1/p" | head -n 1 || true
}
# vm_detect_runners(base_dir): parâmetros dos run_*.sh instalados.
vm_detect_runners() {
  local base="${1}" r f v
  r="$(_vd_root)"
  f="${r}${base}/scripts/run_suap.sh"
  if [ -f "${f}" ]; then
    v="$(sed -nE 's/^[[:space:]]*NUM_WORKERS=([0-9]+)([[:space:]]*#.*)?[[:space:]]*$/\1/p' "${f}" | head -n 1)"
    [ -n "${v}" ] || v="$(grep -oE '(-w|--workers)[ =][0-9]+' "${f}" | head -n 1 | grep -oE '[0-9]+$')"
    [ -n "${v}" ] && _vd_emit "GUNICORN_WORKERS" "${v}" "${f}" 0
    v="$(grep -oE -- '--threads[ =][0-9]+' "${f}" | head -n 1 | grep -oE '[0-9]+$' || true)"
    [ -n "${v}" ] || v="$(sed -nE 's/^[[:space:]]*NUM_THREADS=([0-9]+)([[:space:]]*#.*)?[[:space:]]*$/\1/p' "${f}" | head -n 1)"
    [ -n "${v}" ] && _vd_emit "GUNICORN_THREADS" "${v}" "${f}" 0
  fi
  f="${r}${base}/scripts/run_celery_worker.sh"
  if [ -f "${f}" ]; then
    v="$(grep -oE -- '--autoscale[ =][0-9]+,[0-9]+' "${f}" | head -n 1 | grep -oE '[0-9]+,[0-9]+$')"
    if [ -n "${v}" ]; then
      _vd_emit "CELERY_MAX_WORKERS" "${v%,*}" "${f}" 0
      _vd_emit "CELERY_MIN_WORKERS" "${v#*,}" "${f}" 0
    fi
    v="$(grep -oE -- '-Q [A-Za-z0-9_,.-]+' "${f}" | head -n 1 | cut -d' ' -f2)"
    # Fila fixa no -Q ou, quando o -Q usa $CELERY_QUEUE, o padrão CELERY_QUEUE=${CELERY_QUEUE:-fila}
    [ -n "${v}" ] && [ "${v#\$}" != "${v}" ] && v=""
    [ -n "${v}" ] || v="$(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?CELERY_QUEUE=\$\{CELERY_QUEUE:-([A-Za-z0-9_,.-]+)\}.*/\2/p' "${f}" | head -n 1 || true)"
    [ -n "${v}" ] && _vd_emit "CELERY_QUEUE" "${v}" "${f}" 0
    v="$(grep -vE '^[[:space:]]*#' "${f}" | grep -oE -- '--max-memory-per-child[ =][0-9]+' | head -n 1 | grep -oE '[0-9]+$' || true)"
    [ -n "${v}" ] && _vd_emit "CELERY_MAX_MEMORY_PER_CHILD" "${v}" "${f}" 0
    v="$(grep -vE '^[[:space:]]*#' "${f}" | grep -oE -- '--max-tasks-per-child[ =][0-9]+' | head -n 1 | grep -oE '[0-9]+$' || true)"
    [ -n "${v}" ] && _vd_emit "CELERY_MAX_TASKS_PER_CHILD" "${v}" "${f}" 0
    v="$(grep -vE '^[[:space:]]*#' "${f}" | sed -nE 's#^[[:space:]]*(source|\.)[[:space:]]+([^ ]+)/bin/activate.*#\2#p' | head -n 1 || true)"
    [ -n "${v}" ] && _vd_emit "VENV_DIR" "${v}" "${f}" 0
  fi
  f="${r}${base}/scripts/run_celery_flower.sh"
  if [ -f "${f}" ]; then
    v="$(grep -oE -- '--basic[-_]auth=[^ "]+' "${f}" | head -n 1 | cut -d= -f2-)"
    [ -n "${v}" ] && [ "${v#\$}" = "${v}" ] && _vd_emit "CELERY_FLOWER_AUTH" "${v}" "${f}" 1
    v="$(grep -oE -- '(-b|--broker)[ =][a-z]+://[^ "]+' "${f}" | head -n 1 | sed -E 's/^(-b|--broker)[ =]//' || true)"
    [ -n "${v}" ] || v="$(_vd_default "${f}" CELERY_BROKER_URL)"
    [ -n "${v}" ] && _vd_emit "CELERY_BROKER_URL" "${v}" "${f}" 1
    [ -n "$(_vd_default "${f}" CELERY_FLOWER_AUTH)" ] && [ -z "$(grep -oE -- '--basic[-_]auth=[^ "$]+' "${f}" | head -n 1 || true)" ] \
      && _vd_emit "CELERY_FLOWER_AUTH" "$(_vd_default "${f}" CELERY_FLOWER_AUTH)" "${f}" 1
  fi
  return 0
}

# vm_detect_nginx(): upstream, server_name, static/media.
vm_detect_nginx() {
  local r d f v
  r="$(_vd_root)"
  for d in /etc/nginx/sites-enabled /etc/nginx/conf.d; do
    [ -d "${r}${d}" ] || continue
    for f in "${r}${d}"/*; do
      [ -f "${f}" ] || continue
      _vd_emit "NGINX_CONF" "${f}" "${f}" 0
      grep -oE '^[[:space:]]*server[[:space:]]+[0-9A-Za-z._-]+:[0-9]+' "${f}" | awk '{print $2}' | while read -r v; do
        _vd_emit "NGINX_UPSTREAM" "${v}" "${f}" 0
      done
      v="$(sed -nE 's/^[[:space:]]*server_name[[:space:]]+([^;]+);.*/\1/p' "${f}" | head -n 1)"
      [ -n "${v}" ] && _vd_emit "NGINX_SERVER_NAME" "${v}" "${f}" 0
      grep -oE '(^|[{;[:space:]])(alias|root)[[:space:]]+[^;]+;' "${f}" | sed -E 's/^[{;[:space:]]*(alias|root)[[:space:]]+//; s/;$//' | while read -r v; do
        _vd_emit "NGINX_STATIC_PATH" "${v}" "${f}" 0
      done
    done
  done
  return 0
}

# vm_detect_redis(): bind, port e requirepass do redis.conf.
vm_detect_redis() {
  local r f v
  r="$(_vd_root)"
  for f in "${r}/etc/redis/redis.conf" "${r}/etc/redis.conf"; do
    [ -f "${f}" ] || continue
    v="$(sed -nE 's/^bind[[:space:]]+(.+)$/\1/p' "${f}" | head -n 1)"
    [ -n "${v}" ] && _vd_emit "REDIS_BIND" "${v}" "${f}" 0
    v="$(sed -nE 's/^port[[:space:]]+([0-9]+).*/\1/p' "${f}" | head -n 1)"
    [ -n "${v}" ] && _vd_emit "REDIS_PORT" "${v}" "${f}" 0
    v="$(sed -nE 's/^requirepass[[:space:]]+(.+)$/\1/p' "${f}" | head -n 1)"
    [ -n "${v}" ] && _vd_emit "REDIS_PASSWORD" "${v}" "${f}" 1
    return 0
  done
  return 0
}

# vm_detect_systemd(): unidades gunicorn/celery fora do Supervisor.
vm_detect_systemd() {
  local r f
  r="$(_vd_root)"
  for f in "${r}"/etc/systemd/system/*gunicorn* "${r}"/etc/systemd/system/*celery*; do
    [ -f "${f}" ] && _vd_emit "SYSTEMD_UNIT" "$(basename "${f}")" "${f}" 0
  done
  return 0
}

# vm_detect_suap_env(suap_dir): chaves do .env do próprio SUAP (valores só de chaves não secretas).
vm_detect_suap_env() {
  local f
  f="$(_vd_root)${1}/.env"
  [ -f "${f}" ] || return 0
  grep -qE '^[[:space:]]*(DATABASE_URL|SECRET_KEY)=' "${f}" && _vd_emit "SUAP_ENV_FILE" "${f}" "${f}" 0
  return 0
}

# vm_detect_all(): agrega tudo.
vm_detect_all() {
  local out base suapdir
  out="$(vm_detect_supervisor)"
  [ -n "${out}" ] && printf '%s\n' "${out}"
  base="$(printf '%s\n' "${out}" | awk -F'\t' '$1=="BASE_DIR"{print $2; exit}')"
  suapdir="$(printf '%s\n' "${out}" | awk -F'\t' '$1=="SUAP_DIR"{print $2; exit}')"
  [ -n "${base}" ] && vm_detect_runners "${base}"
  [ -n "${suapdir}" ] && vm_detect_suap_env "${suapdir}"
  vm_detect_nginx
  vm_detect_redis
  vm_detect_systemd
  return 0
}

# vm_detect_print(): imprime a saída de vm_detect_all com segredos mascarados.
vm_detect_print() {
  local k v s sec
  while IFS=$'\t' read -r k v s sec; do
    [ -n "${k}" ] || continue
    [ "${sec}" = "1" ] && v="$(mask_secret "${v}")"
    printf '  %-20s = %s  (%s)\n' "${k}" "${v}" "${s}"
  done
}
