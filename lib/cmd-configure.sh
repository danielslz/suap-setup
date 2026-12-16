#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -u
# lib/cmd-configure.sh - suap-setup configure [--detect] [--yes] [--role R] [--mode M] [--dry-run] [--env-file F]
# Assistente (re-executável) que grava no .env as variáveis de gerenciamento de uma VM.
# Cada pergunta usa como padrão: valor atual do .env > valor detectado na VM > padrão interno.
LIB_CONFIGURE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${LIB_CONFIGURE}/common.sh"
# shellcheck source=lib/vm-common.sh
source "${LIB_CONFIGURE}/vm-common.sh"
# shellcheck source=lib/vm-detect.sh
source "${LIB_CONFIGURE}/vm-detect.sh"

declare -A CFG_VAL=()
declare -A CFG_SRC=()
declare -A CFG_SEC=()
CFG_ORDER=()
CFG_DETECTED=""
CFG_YES=0
CFG_DRY=0
CFG_DETECT=0

usage() {
  echo "Uso: suap-setup configure [opções]"
  echo "  --detect           Preenche os padrões a partir da configuração existente da VM"
  echo "                     (Supervisor, run_*.sh, Nginx, Redis); somente leitura"
  echo "  --yes              Aceita todos os padrões, sem perguntas"
  echo "  --role R           app | celery | app+celery | nginx | redis"
  echo "  --mode M           native | docker"
  echo "  --dry-run          Mostra o resultado (segredos mascarados) e não grava nada"
  echo "  --env-file ARQ     Usa ARQ em vez do .env padrão"
  echo "  -h, --help         Mostra esta ajuda"
  echo "Valor padrão de cada pergunta: .env atual > detectado > padrão interno."
  echo "O gerenciador de pacotes Python padrão é o detectado (pip nas VMs atuais); uv só se você escolher."
}

# _cfg_env_get(chave): valor atual do .env, sem executar o arquivo.
_cfg_env_get() {
  local v
  [ -f "${CFG_ENV_FILE}" ] || return 0
  v="$(grep -E "^[[:space:]]*$1=" "${CFG_ENV_FILE}" 2> /dev/null | tail -n 1 | cut -d= -f2-)"
  v="${v%\"}"
  v="${v#\"}"
  v="${v%\'}"
  v="${v#\'}"
  printf '%s' "${v}"
}

# _cfg_detected(chave): imprime "valor<TAB>origem<TAB>secret" da primeira detecção.
_cfg_detected() {
  [ -n "${CFG_DETECTED}" ] || return 0
  printf '%s\n' "${CFG_DETECTED}" | awk -F'\t' -v k="$1" '$1==k {printf "%s\t%s\t%s", $2, $3, $4; exit}'
}

_cfg_is_secret_key() {
  case "$1" in
    CELERY_BROKER_URL | CELERY_FLOWER_AUTH) return 0 ;;
    *) return 1 ;;
  esac
}

# _cfg_show(chave, valor): valor para exibição (mascarado se secreto).
_cfg_show() {
  if [ "${CFG_SEC[$1]:-0}" = "1" ]; then
    case "$1" in
      CELERY_BROKER_URL) mask_url "$2" ;;
      *) mask_secret "$2" ;;
    esac
  else
    printf '%s\n' "$2"
  fi
}

# _cfg_set(chave, valor, origem, secret)
_cfg_set() {
  local k="$1"
  if [ -z "${CFG_SRC[$k]+x}" ]; then
    CFG_ORDER+=("${k}")
  fi
  CFG_VAL[$k]="$2"
  CFG_SRC[$k]="$3"
  CFG_SEC[$k]="${4:-0}"
}

# _cfg_default(chave, padrão_interno): define DEF_VAL, DEF_SRC e DEF_SEC.
_cfg_default() {
  local k="$1" builtin="$2" cur det
  DEF_SEC=0
  _cfg_is_secret_key "${k}" && DEF_SEC=1
  cur="$(_cfg_env_get "${k}")"
  if [ -n "${cur}" ]; then
    DEF_VAL="${cur}"
    DEF_SRC="${CFG_ENV_FILE}"
    return 0
  fi
  det="$(_cfg_detected "${k}")"
  if [ -n "${det}" ]; then
    DEF_VAL="${det%%$'\t'*}"
    det="${det#*$'\t'}"
    DEF_SRC="detectado em ${det%%$'\t'*}"
    [ "${det##*$'\t'}" = "1" ] && DEF_SEC=1
    return 0
  fi
  DEF_VAL="${builtin}"
  DEF_SRC="padrão"
}

# _cfg_ask(chave, rótulo, padrão_interno): pergunta (ou aceita o padrão com --yes).
_cfg_ask() {
  local k="$1" label="$2" ans
  _cfg_default "${k}" "$3"
  CFG_SEC[$k]="${DEF_SEC}"
  if [ "${CFG_YES}" = "1" ]; then
    _cfg_set "${k}" "${DEF_VAL}" "${DEF_SRC}" "${DEF_SEC}"
    return 0
  fi
  ans=""
  read -r -p "${label} [$(_cfg_show "${k}" "${DEF_VAL}")] (${DEF_SRC}): " ans || true
  if [ -n "${ans}" ]; then
    _cfg_set "${k}" "${ans}" "informado" "${DEF_SEC}"
  else
    _cfg_set "${k}" "${DEF_VAL}" "${DEF_SRC}" "${DEF_SEC}"
  fi
}

# _cfg_yes_no(chave, rótulo, padrão yes|no): normaliza para yes|no.
_cfg_yes_no() {
  local k="$1" v
  _cfg_ask "$k" "$2 (yes/no)" "$3"
  v="${CFG_VAL[$k]}"
  case "${v}" in
    s | S | y | Y | sim | yes | YES) v="yes" ;;
    n | N | nao | não | no | NO) v="no" ;;
    *)
      msg_error "Valor inválido para ${k}: ${v} (use yes ou no)."
      exit 1
      ;;
  esac
  CFG_VAL[$k]="${v}"
}

_cfg_expand() {
  local v="$1"
  v="${v//\$\{BASE_DIR\}/${CFG_VAL[BASE_DIR]:-}}"
  v="${v//\$\{SUAP_DIR\}/${CFG_VAL[SUAP_DIR]:-}}"
  printf '%s' "${v}"
}

configure_main() {
  local arg_role="" arg_mode="" env_arg=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --detect) CFG_DETECT=1 ;;
      --yes | -y) CFG_YES=1 ;;
      --dry-run) CFG_DRY=1 ;;
      --role | --mode | --env-file)
        if [ $# -lt 2 ]; then
          msg_error "$1 exige um valor."
          exit 1
        fi
        case "$1" in
          --role) arg_role="$2" ;;
          --mode) arg_mode="$2" ;;
          --env-file) env_arg="$2" ;;
        esac
        shift
        ;;
      -h | --help)
        usage
        return 0
        ;;
      *)
        msg_error "Opção desconhecida: $1"
        usage
        exit 1
        ;;
    esac
    shift
  done

  if [ -n "${arg_role}" ] && ! suap_role_valid "${arg_role}"; then
    msg_error "Papel inválido: ${arg_role} (use: ${SUAP_VALID_ROLES})."
    exit 1
  fi
  if [ -n "${arg_mode}" ] && [ "${arg_mode}" != "native" ] && [ "${arg_mode}" != "docker" ]; then
    msg_error "Modo inválido: ${arg_mode} (use: native ou docker)."
    exit 1
  fi

  CFG_ENV_FILE="${env_arg:-$(suap_setup_resolve_env_file)}"

  echo "${GREEN}=== suap-setup configure ===${NO_COLOR}"
  echo "  .env: ${CFG_ENV_FILE}"
  [ "${CFG_DRY}" = "1" ] && msg_skip "Modo --dry-run: nada será gravado."

  if [ "${CFG_DETECT}" = "1" ]; then
    CFG_DETECTED="$(vm_detect_all)"
    if [ -n "${CFG_DETECTED}" ]; then
      msg_action "Configuração detectada na VM (somente leitura):"
      printf '%s\n' "${CFG_DETECTED}" | vm_detect_print
    else
      msg_skip "Nenhuma configuração existente detectada."
    fi
  fi

  # Modo
  local mode
  if [ -n "${arg_mode}" ]; then
    mode="${arg_mode}"
    _cfg_set SUAP_NODE_MODE "${mode}" "--mode" 0
  else
    _cfg_ask SUAP_NODE_MODE "Modo de uso (native|docker)" "native"
    mode="${CFG_VAL[SUAP_NODE_MODE]}"
    if [ "${mode}" != "native" ] && [ "${mode}" != "docker" ]; then
      msg_error "Modo inválido: ${mode} (use: native ou docker)."
      exit 1
    fi
  fi

  if [ "${mode}" = "docker" ]; then
    _cfg_ask SUAP_DEPLOY_DIR "Diretório do suap_deploy" "/opt/suap_deploy"
    _cfg_finish
    return $?
  fi

  # Papel
  local role
  if [ -n "${arg_role}" ]; then
    role="${arg_role}"
    _cfg_set SUAP_NODE_ROLE "${role}" "--role" 0
  else
    _cfg_ask SUAP_NODE_ROLE "Papel da VM (${SUAP_VALID_ROLES// /|})" ""
    role="${CFG_VAL[SUAP_NODE_ROLE]}"
    if ! suap_role_valid "${role}"; then
      msg_error "Papel inválido ou não informado: '${role}' (use --role: ${SUAP_VALID_ROLES})."
      exit 1
    fi
  fi

  case "${role}" in
    nginx | redis)
      msg_skip "Papel ${role}: somente diagnóstico (suap-setup doctor); nenhuma outra variável é necessária."
      _cfg_finish
      return $?
      ;;
  esac

  # Caminhos
  _cfg_ask BASE_DIR "Diretório base (BASE_DIR)" "/opt"
  _cfg_ask SUAP_DIR "Diretório do código do SUAP (SUAP_DIR)" '${BASE_DIR}/suap'
  _cfg_ask VENV_DIR "Diretório do virtualenv (VENV_DIR)" '${SUAP_DIR}/.venv'
  _cfg_ask SUAP_GIT_URL "URL do repositório Git do SUAP" ""
  _cfg_ask SUAP_GIT_BRANCH "Branch do Git" ""
  _cfg_ask SUAP_GIT_SSH_KEY "Chave SSH privada para o git (vazio = padrão do usuário; a senha é pedida a cada execução, nunca gravada)" ""

  # Parâmetros por papel
  case "${role}" in
    app | app+celery)
      _cfg_ask GUNICORN_WORKERS "Gunicorn: workers" "5"
      _cfg_ask GUNICORN_THREADS "Gunicorn: threads por worker" "1"
      ;;
  esac
  case "${role}" in
    celery | app+celery)
      _cfg_ask CELERY_BROKER_URL "Celery: URL do broker" "redis://127.0.0.1:6379/3"
      _cfg_ask CELERY_FLOWER_AUTH "Flower: usuario:senha" "admin:admin"
      _cfg_ask CELERY_MAX_WORKERS "Celery: máximo de workers" "5"
      _cfg_ask CELERY_MIN_WORKERS "Celery: mínimo de workers" "2"
      _cfg_ask CELERY_QUEUE "Celery: filas (separadas por vírgula)" "geral,beat"
      _cfg_ask CELERY_MAX_MEMORY_PER_CHILD "Celery: reciclar processo filho acima de N KiB de memória (vazio = desligado; ex.: 1500000)" ""
      _cfg_ask CELERY_MAX_TASKS_PER_CHILD "Celery: reciclar processo filho após N tarefas (vazio = desligado; ex.: 100)" ""
      _cfg_ask CELERY_EXTRA_ARGS "Celery: argumentos extras do worker (vazio = nenhum)" ""
      ;;
  esac

  # Gerenciador de pacotes: padrão = detectado (pip nas VMs atuais); uv só se escolhido.
  local venv_path detected_pkg
  venv_path="$(_cfg_expand "${CFG_VAL[VENV_DIR]}")"
  detected_pkg="$(SUAP_PYTHON_PKG="" detect_pkg_manager "${SUAP_DETECT_ROOT:-}${venv_path}")"
  _cfg_ask SUAP_PYTHON_PKG "Gerenciador de pacotes Python (pip|uv)" "${detected_pkg:-pip}"
  case "${CFG_VAL[SUAP_PYTHON_PKG]}" in
    pip | uv) ;;
    *)
      msg_error "Gerenciador inválido: ${CFG_VAL[SUAP_PYTHON_PKG]} (use pip ou uv)."
      exit 1
      ;;
  esac

  # Padrões do update (somente papéis com aplicação SUAP)
  case "${role}" in
    app | app+celery)
      _cfg_yes_no SUAP_UPDATE_MIGRATE "Update: executar migrate nesta VM (com várias VMs app, deixe yes em apenas uma)" "no"
      _cfg_yes_no SUAP_UPDATE_COLLECTSTATIC "Update: executar collectstatic" "yes"
      _cfg_yes_no SUAP_UPDATE_SYNC_PERMISSIONS "Update: sincronizar permissões" "no"
      _cfg_ask SUAP_UPDATE_POST_COLLECTSTATIC_HOOK "Update: script executado após o collectstatic, ex.: copiar estáticos para S3 (vazio = nenhum)" ""
      _cfg_ask SUAP_UPDATE_POST_CODE_HOOK "Update: script executado após atualizar o código e as dependências, ex.: gravar a versão (vazio = nenhum)" ""
      ;;
    celery)
      _cfg_yes_no SUAP_UPDATE_COLLECTSTATIC "Update: executar collectstatic (ex.: relatórios PDF usam os estáticos)" "no"
      _cfg_ask SUAP_UPDATE_POST_COLLECTSTATIC_HOOK "Update: script executado após o collectstatic, ex.: copiar estáticos para S3 (vazio = nenhum)" ""
      _cfg_ask SUAP_UPDATE_POST_CODE_HOOK "Update: script executado após atualizar o código e as dependências, ex.: gravar a versão (vazio = nenhum)" ""
      ;;
  esac

  _cfg_finish
}

# _cfg_finish: mostra o resultado e grava (exceto em --dry-run).
_cfg_finish() {
  local k v changed=0
  echo ""
  echo "Resultado:"
  for k in "${CFG_ORDER[@]}"; do
    v="${CFG_VAL[$k]}"
    [ -n "${v}" ] || continue
    printf '  %s=%s  (%s)\n' "${k}" "$(_cfg_show "${k}" "${v}")" "${CFG_SRC[$k]}"
  done
  if [ "${CFG_DRY}" = "1" ]; then
    msg_skip "--dry-run: nenhum arquivo foi gravado."
    return 0
  fi
  mkdir -p "$(dirname "${CFG_ENV_FILE}")"
  for k in "${CFG_ORDER[@]}"; do
    v="${CFG_VAL[$k]}"
    [ -n "${v}" ] || continue
    if [ -f "${CFG_ENV_FILE}" ] && [ "$(_cfg_env_get "${k}")" = "${v}" ] && grep -qE "^${k}=" "${CFG_ENV_FILE}"; then
      continue
    fi
    env_set_var "${CFG_ENV_FILE}" "${k}" "${v}"
    changed=1
  done
  [ -f "${CFG_ENV_FILE}" ] && chmod 600 "${CFG_ENV_FILE}"
  if [ "${changed}" = "1" ]; then
    msg_action "Configuração gravada em ${CFG_ENV_FILE} (permissão 600)."
  else
    msg_skip "Nada a alterar em ${CFG_ENV_FILE}."
  fi
  echo "Próximo passo: suap-setup doctor"
}

if [ "${SUAP_CONFIGURE_SOURCE_ONLY:-0}" != "1" ]; then
  configure_main "$@"
  exit $?
fi
