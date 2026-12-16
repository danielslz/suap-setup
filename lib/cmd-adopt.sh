#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -u
# lib/cmd-adopt.sh - suap-setup host adopt [--role R] [--dry-run] [--yes] [--no-doctor]
# Adota uma VM configurada manualmente: instala somente os .conf do Supervisor e os
# run_*.sh do papel, com backup. Não instala pacotes, não altera o código do SUAP nem o venv.
LIB_ADOPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${LIB_ADOPT}/common.sh"
# shellcheck source=lib/vm-common.sh
source "${LIB_ADOPT}/vm-common.sh"
ADOPT_PROJECT_ROOT="$(cd "${LIB_ADOPT}/.." && pwd)"
ADOPT_CHANGED_CONF=0
ADOPT_CHANGED_ANY=0
ADOPT_BACKUP_DIR=""
ADOPT_DRY=0
usage() {
  echo "Uso: suap-setup host adopt [--role R] [--only P[,P...]] [--no-env] [--dry-run] [--yes] [--no-doctor]"
  echo "  --role R       app | celery | app+celery (padrão: SUAP_NODE_ROLE do .env)"
  echo "  --only P,...   Adota só os programas indicados (ex.: celery_worker); os demais do papel ficam como estão"
  echo "  --no-env       Não copia o .env central para \${BASE_DIR}/.env"
  echo "  --dry-run      Mostra o que seria feito e não altera nada (o doctor roda só antes)"
  echo "  --yes          Não pergunta confirmação"
  echo "  --no-doctor    Não executa o doctor antes e depois"
  echo "  -h, --help     Mostra esta ajuda"
  echo "Instala apenas os .conf do Supervisor e os run_*.sh do papel, copia o .env central"
  echo "para \${BASE_DIR}/.env (root:<grupo do usuário do Supervisor>, modo 640) e executa 'supervisorctl reread/update' somente se"
  echo "um .conf mudou. Arquivos diferentes são salvos em <estado>/adopt-backups/<data>/."
  echo "O .env copiado fica root:<grupo do usuário do Supervisor> modo 640, para os runners (ex.: www-data) o lerem."
  echo "Não instala pacotes e não altera o código do SUAP nem o venv."
  echo "Variável SUAP_SUPERVISOR_CONF_DIR sobrescreve o diretório de confs do Supervisor."
}
# _adopt_env_get(arquivo, chave): valor do .env sem executá-lo.
_adopt_env_get() {
  local v
  v="$(grep -E "^[[:space:]]*$2=" "$1" 2> /dev/null | tail -n 1 | cut -d= -f2-)"
  v="${v%\"}"
  v="${v#\"}"
  v="${v%\'}"
  v="${v#\'}"
  v="${v//\$\{BASE_DIR\}/${ADOPT_BASE_DIR:-}}"
  printf '%s' "${v}"
}
# _adopt_backup(arquivo): copia para o diretório de backup (criado sob demanda).
_adopt_backup() {
  local f="$1"
  if [ -z "${ADOPT_BACKUP_DIR}" ]; then
    ADOPT_BACKUP_DIR="$(suap_setup_resolve_state_dir)/adopt-backups/$(date +%Y%m%d%H%M%S)"
    mkdir -p "${ADOPT_BACKUP_DIR}"
  fi
  cp -p "${f}" "${ADOPT_BACKUP_DIR}/$(basename "${f}")"
}
# _adopt_install(origem, destino, modo, tipo): instala se diferente (tipo: conf|runner|env).
_adopt_install() {
  local src="$1" dest="$2" mode="$3" kind="$4"
  if [ -f "${dest}" ] && cmp -s "${src}" "${dest}"; then
    if [ "${mode}" = "755" ] && [ ! -x "${dest}" ]; then
      if [ "${ADOPT_DRY}" = "1" ]; then
        echo "DRY-RUN: chmod +x ${dest}"
      else
        chmod 755 "${dest}"
        msg_action "Permissão de execução ajustada: ${dest}"
      fi
      ADOPT_CHANGED_ANY=1
      return 0
    fi
    msg_skip "${dest} já está igual ao modelo"
    return 0
  fi
  ADOPT_CHANGED_ANY=1
  [ "${kind}" = "conf" ] && ADOPT_CHANGED_CONF=1
  if [ "${ADOPT_DRY}" = "1" ]; then
    if [ -f "${dest}" ]; then
      echo "DRY-RUN: backup e substituição de ${dest}"
    else
      echo "DRY-RUN: instalar ${dest}"
    fi
    return 0
  fi
  if [ -f "${dest}" ]; then
    _adopt_backup "${dest}"
  fi
  mkdir -p "$(dirname "${dest}")"
  cp "${src}" "${dest}"
  chmod "${mode}" "${dest}"
  # .env dos runners: os programas rodam como o usuário do Supervisor (ex.: www-data), que precisa lê-lo.
  if [ "${kind}" = "env" ] && [ -n "${ADOPT_ENV_GROUP:-}" ]; then
    if chown "root:${ADOPT_ENV_GROUP}" "${dest}" 2> /dev/null; then
      chmod 640 "${dest}"
    else
      msg_error "Não foi possível ajustar o dono de ${dest}; os runners (${ADOPT_SVC_USER}) podem não conseguir lê-lo."
    fi
  fi
  msg_action "Instalado: ${dest}"
}
_adopt_doctor() {
  [ "${ADOPT_NO_DOCTOR}" = "1" ] && return 0
  echo "${GREEN}--- doctor ($1) ---${NO_COLOR}"
  bash "${LIB_ADOPT}/cmd-doctor.sh" --no-fetch --role "${ADOPT_ROLE}" || msg_error "doctor reportou falhas (${1})."
}
adopt_main() {
  local arg_role="" yes=0 prog conf_dir env_file tmp
  local orig_args=("$@")
  ADOPT_NO_DOCTOR=0
  local only="" no_env=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --role)
        [ $# -ge 2 ] || { msg_error "--role exige um valor."; exit 1; }
        arg_role="$2"
        shift
        ;;
      --only)
        [ $# -ge 2 ] || { msg_error "--only exige um valor."; exit 1; }
        only="${only:+${only},}$2"
        shift
        ;;
      --no-env) no_env=1 ;;
      --dry-run) ADOPT_DRY=1 ;;
      --yes) yes=1 ;;
      --no-doctor) ADOPT_NO_DOCTOR=1 ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        msg_error "Opção desconhecida: $1"
        usage
        exit 1
        ;;
    esac
    shift
  done
  env_file="$(suap_setup_resolve_env_file)"
  ADOPT_ROLE="${arg_role:-${SUAP_NODE_ROLE:-}}"
  [ -n "${ADOPT_ROLE}" ] || ADOPT_ROLE="$(_adopt_env_get "${env_file}" SUAP_NODE_ROLE)"
  if [ -z "${ADOPT_ROLE}" ]; then
    msg_error "Papel não definido. Use --role ou rode 'suap-setup configure' (SUAP_NODE_ROLE)."
    exit 1
  fi
  if ! suap_role_valid "${ADOPT_ROLE}"; then
    msg_error "Papel inválido: ${ADOPT_ROLE} (use: ${SUAP_VALID_ROLES})."
    exit 1
  fi
  if [ -z "$(suap_role_programs "${ADOPT_ROLE}")" ]; then
    msg_error "O papel '${ADOPT_ROLE}' não usa Supervisor. Use 'suap-setup doctor'."
    exit 1
  fi
  if [ -n "${only}" ]; then
    local sel
    for sel in ${only//,/ }; do
      if ! suap_role_programs "${ADOPT_ROLE}" | grep -qx "${sel}"; then
        msg_error "Programa '${sel}' não pertence ao papel ${ADOPT_ROLE} (use: $(suap_role_programs "${ADOPT_ROLE}" | tr '\n' ' '))."
        exit 1
      fi
    done
  fi
  if [ ! -f "${env_file}" ]; then
    msg_error ".env não encontrado: ${env_file}. Execute 'suap-setup configure' antes."
    exit 1
  fi
  ADOPT_BASE_DIR="$(_adopt_env_get "${env_file}" BASE_DIR)"
  ADOPT_BASE_DIR="${ADOPT_BASE_DIR:-/opt}"
  ADOPT_SUAP_DIR="$(_adopt_env_get "${env_file}" SUAP_DIR)"
  ADOPT_SUAP_DIR="${ADOPT_SUAP_DIR:-${ADOPT_BASE_DIR}/suap}"
  if [ -n "${SUAP_SUPERVISOR_CONF_DIR:-}" ]; then
    conf_dir="${SUAP_SUPERVISOR_CONF_DIR}"
  else
    detect_distro
    conf_dir="$(get_supervisor_conf_dir)"
  fi
  if [ -z "${conf_dir}" ]; then
    msg_error "Diretório de configuração do Supervisor não identificado."
    exit 1
  fi

  if [ "${EUID}" -ne 0 ] && [ "${ADOPT_DRY}" != "1" ] && [ "${SUAP_SETUP_NO_SUDO:-}" != "1" ]; then
    msg_action "Elevando permissões com sudo..."
    exec sudo bash "$0" "${orig_args[@]+"${orig_args[@]}"}"
  fi

  echo "${GREEN}=== suap-setup host adopt (papel: ${ADOPT_ROLE}) ===${NO_COLOR}"
  echo "BASE_DIR=${ADOPT_BASE_DIR}  SUAP_DIR=${ADOPT_SUAP_DIR}  Supervisor=${conf_dir}"
  [ "${ADOPT_DRY}" = "1" ] && msg_action "Modo --dry-run: nada será alterado"
  if [ "${yes}" != "1" ] && [ "${ADOPT_DRY}" != "1" ]; then
    ask_yes_no "Instalar as confs/runners do papel ${ADOPT_ROLE} (com backup)?" s || {
      msg_skip "Cancelado."
      exit 0
    }
  fi

  _adopt_doctor "antes"

  if [ "${ADOPT_DRY}" != "1" ]; then
    mkdir -p "${ADOPT_BASE_DIR}/scripts" "${ADOPT_BASE_DIR}/logs"
  fi
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '${tmp}'" EXIT
  while IFS= read -r prog; do
    if [ -n "${only}" ] && ! printf '%s\n' ${only//,/ } | grep -qx "${prog}"; then
      msg_skip "${prog}: fora de --only, mantido como está"
      continue
    fi
    render_supervisor_conf "${ADOPT_PROJECT_ROOT}/supervisor/${prog}.conf" "${ADOPT_BASE_DIR}" "${ADOPT_SUAP_DIR}" > "${tmp}/${prog}.conf"
    _adopt_install "${tmp}/${prog}.conf" "${conf_dir%/}/${prog}.conf" 644 conf
    _adopt_install "${ADOPT_PROJECT_ROOT}/supervisor/run_${prog}.sh" "${ADOPT_BASE_DIR}/scripts/run_${prog}.sh" 755 runner
  done < <(suap_role_programs "${ADOPT_ROLE}")
  ADOPT_SVC_USER="$(supervisor_conf_user "${ADOPT_PROJECT_ROOT}/supervisor/$(suap_role_programs "${ADOPT_ROLE}" | head -n 1).conf")"
  ADOPT_ENV_GROUP=""
  if [ -n "${ADOPT_SVC_USER}" ] && id "${ADOPT_SVC_USER}" > /dev/null 2>&1; then
    ADOPT_ENV_GROUP="$(id -gn "${ADOPT_SVC_USER}")"
  fi
  if [ "${no_env}" = "1" ]; then
    msg_skip "--no-env: ${ADOPT_BASE_DIR}/.env não foi tocado"
  elif [ "$(readlink -f "${env_file}")" != "$(readlink -f "${ADOPT_BASE_DIR}/.env" 2> /dev/null || echo "${ADOPT_BASE_DIR}/.env")" ]; then
    _adopt_install "${env_file}" "${ADOPT_BASE_DIR}/.env" 600 env
  fi

  if [ "${ADOPT_CHANGED_CONF}" = "1" ]; then
    if [ "${ADOPT_DRY}" = "1" ]; then
      echo "DRY-RUN: supervisorctl reread && supervisorctl update"
    else
      supervisorctl reread
      supervisorctl update
    fi
  else
    msg_skip "Nenhum .conf alterado, pulando supervisorctl"
  fi
  if [ -n "${ADOPT_BACKUP_DIR}" ]; then
    msg_action "Backups salvos em: ${ADOPT_BACKUP_DIR} (restaurar = cp de volta)"
  fi
  if [ "${ADOPT_CHANGED_ANY}" = "1" ] && [ "${ADOPT_DRY}" != "1" ]; then
    echo "Runners alterados só valem após reiniciar os programas (supervisorctl restart <programa>)."
  fi

  # Em --dry-run nada mudou: o doctor "depois" seria idêntico ao "antes".
  [ "${ADOPT_DRY}" = "1" ] || _adopt_doctor "depois"
  return 0
}
if [ "${SUAP_ADOPT_SOURCE_ONLY:-0}" != "1" ]; then
  adopt_main "$@"
  exit $?
fi
