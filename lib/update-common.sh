#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/update-common.sh - Atualização do SUAP em VM de produção (compartilhada por deb|rpm|arch).
# Deve ser carregado com `source` após lib/common.sh. Uso: suap_update_main "$@"
# Ordem de resolução de cada etapa opcional: flag > SUAP_UPDATE_* no .env > prompt/padrão.

# shellcheck source=lib/vm-common.sh
source "${SCRIPT_DIR}/lib/vm-common.sh"

_UPD_DRY=0
_UPD_YES=0
_UPD_NO_DOCTOR=0
_UPD_ROLLBACK=0
_UPD_REF=""
_UPD_F_MIGRATE=""
_UPD_F_COLLECT=""
_UPD_F_SYNC=""
_UPD_PROGRAMS=()
_UPD_RESTART_FLOWER=0
_UPD_NO_HOOKS=0
_UPD_FORCE=0
_UPD_FLOWER_SKIPPED=0

_upd_usage() {
  echo "Uso: suap-setup host update [opções]"
  echo "  --yes                          Não pergunta; usa SUAP_UPDATE_* do .env ou os padrões (migrate=não, collectstatic=sim, sync_permissions=não)"
  echo "  --migrate | --no-migrate"
  echo "  --collectstatic | --no-collectstatic"
  echo "  --sync-permissions | --no-sync-permissions"
  echo "  --restart-flower               Reinicia também o celery_flower (por padrão ele só reinicia se as dependências dele mudarem)"
  echo "  --no-hooks                     Não executa SUAP_UPDATE_POST_CODE_HOOK nem SUAP_UPDATE_POST_COLLECTSTATIC_HOOK"
  echo "  --force                        Executa o fluxo completo mesmo se o código já estiver atualizado"
  echo "  --ref <tag|branch>             Atualiza para a tag/branch indicada (git fetch + checkout)"
  echo "  --rollback                     Volta ao commit salvo antes da última atualização"
  echo "  --dry-run                      Mostra o que seria feito, sem alterar nada"
  echo "  --no-doctor                    Não executa o doctor ao final"
  echo "  -h, --help                     Mostra esta ajuda"
  echo "Exemplos:"
  echo "  suap-setup host update --dry-run"
  echo "  suap-setup host update --yes --no-sync-permissions"
  echo "  suap-setup host update --ref v1.2.3"
  echo "  suap-setup host update --rollback"
}

# _upd_do(cmd...): executa, ou apenas imprime em --dry-run.
_upd_do() {
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: $*"
    return 0
  fi
  "$@"
}

_upd_state_file() {
  echo "$(suap_setup_resolve_state_dir)/update-rollback"
}

_upd_state_get() {
  grep -E "^$1=" "$(_upd_state_file)" 2> /dev/null | tail -n 1 | cut -d= -f2-
}

_upd_save_state() {
  local f
  f="$(_upd_state_file)"
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: salvar commit ${1} (branch ${2}) em ${f}"
    return 0
  fi
  mkdir -p "$(dirname "${f}")"
  printf 'commit=%s\nbranch=%s\ntimestamp=%s\n' "${1}" "${2}" "$(date +%Y-%m-%dT%H:%M:%S)" > "${f}"
}

# _upd_descendants(pid): PIDs descendentes (um por linha).
_upd_descendants() {
  local c
  for c in $(pgrep -P "${1}" 2> /dev/null); do
    echo "${c}"
    _upd_descendants "${c}"
  done
}
# _upd_collect_pids: PIDs dos programas que serão parados e de todos os seus descendentes.
_upd_collect_pids() {
  local prog pid out
  if [ "${#_UPD_PROGRAMS[@]}" -gt 0 ]; then
    out="$(for prog in "${_UPD_PROGRAMS[@]}"; do supervisorctl pid "${prog}" 2> /dev/null; done)"
  else
    out="$(supervisorctl pid all 2> /dev/null)"
  fi
  for pid in ${out}; do
    case "${pid}" in '' | *[!0-9]* | 0) continue ;; esac
    echo "${pid}"
    _upd_descendants "${pid}"
  done | sort -un
}
# _upd_wait_gone(pids...): espera todos terminarem, até SUAP_UPDATE_STOP_TIMEOUT s (padrão 900).
# O Supervisor pode devolver o controle antes: depois de stopwaitsecs ele manda SIGKILL ao processo principal,
# mas workers filhos seguem terminando a requisição/tarefa em andamento e ainda seguram a porta ou o código.
_upd_wait_gone() {
  local timeout="${SUAP_UPDATE_STOP_TIMEOUT:-900}" waited=0 alive p
  case "${timeout}" in '' | *[!0-9]*) timeout=900 ;; esac
  while :; do
    alive=()
    for p in "$@"; do
      kill -0 "${p}" 2> /dev/null && alive+=("${p}")
    done
    [ "${#alive[@]}" -eq 0 ] && return 0
    if [ "${waited}" -ge "${timeout}" ]; then
      msg_error "Processos ainda ativos após ${timeout}s: ${alive[*]}"
      return 1
    fi
    if [ "${waited}" -eq 0 ] || [ $((waited % 15)) -eq 0 ]; then
      msg_action "Aguardando ${#alive[@]} processo(s) terminarem a requisição/tarefa em andamento (${waited}s/${timeout}s): ${alive[*]}"
    fi
    sleep 1
    waited=$((waited + 1))
  done
}
_upd_stop() {
  local pids=()
  msg_action "Parando serviços do Supervisor..."
  if [ "${_UPD_DRY}" != "1" ]; then
    mapfile -t pids < <(_upd_collect_pids)
  fi
  if [ "${#_UPD_PROGRAMS[@]}" -gt 0 ]; then
    _upd_do supervisorctl stop "${_UPD_PROGRAMS[@]}"
  else
    _upd_do supervisorctl stop all
  fi
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: aguardaria os processos terminarem (até ${SUAP_UPDATE_STOP_TIMEOUT:-900}s) antes de continuar"
    return 0
  fi
  if [ "${#pids[@]}" -gt 0 ] && ! _upd_wait_gone "${pids[@]}"; then
    msg_error "Os serviços foram parados, mas há processos antigos ainda rodando; subir de novo agora conflitaria com eles (porta/código)."
    msg_error "O código NÃO foi alterado. Aguarde os processos terminarem (ou encerre-os) e rode: suap-setup host update"
    exit 1
  fi
}

_upd_start() {
  if [ "${#_UPD_PROGRAMS[@]}" -gt 0 ]; then
    _upd_do supervisorctl start "${_UPD_PROGRAMS[@]}"
  else
    _upd_do supervisorctl start all
  fi
}

# _upd_restore_code(commit, branch): devolve o código ao commit salvo.
_upd_restore_code() {
  local commit="${1}" branch="${2}"
  if [ -n "${branch}" ] && [ "${branch}" != "HEAD" ] && git rev-parse --verify -q "${branch}" > /dev/null; then
    _upd_do git checkout -q "${branch}" && _upd_do git reset -q --hard "${commit}"
  else
    _upd_do git checkout -q --detach "${commit}"
  fi
}

# _upd_fail(mensagem): restaura o código (se o HEAD mudou), reinicia serviços e sai com 1.
_upd_fail() {
  msg_error "${1}"
  if [ -n "${_UPD_OLD:-}" ] && [ "$(git rev-parse HEAD 2> /dev/null)" != "${_UPD_OLD}" ]; then
    msg_action "Restaurando o código para ${_UPD_OLD}..."
    _upd_restore_code "${_UPD_OLD}" "${_UPD_OLD_BRANCH}"
  fi
  msg_action "Reiniciando serviços..."
  _upd_start
  exit 1
}

# _upd_choice(flag, SUAP_UPDATE_x, padrão[s|n], pergunta): ecoa yes|no.
_upd_choice() {
  local flag="${1}" envv="${2}" def="${3}" prompt="${4}"
  case "${flag}" in yes | no)
    echo "${flag}"
    return 0
    ;;
  esac
  case "${envv}" in yes | no)
    echo "${envv}"
    return 0
    ;;
  esac
  if [ "${_UPD_YES}" = "1" ] || [ "${_UPD_DRY}" = "1" ]; then
    [ "${def}" = "s" ] && echo yes || echo no
    return 0
  fi
  if ask_yes_no "${prompt}" "${def}"; then echo yes; else echo no; fi
}

# Escolhe o arquivo de requisitos para pip.
_upd_requirements_file() {
  local c
  if [ -n "${SUAP_REQUIREMENTS_FILE:-}" ]; then
    case "${SUAP_REQUIREMENTS_FILE}" in
      /*) c="${SUAP_REQUIREMENTS_FILE}" ;;
      *) c="${SUAP_DIR}/${SUAP_REQUIREMENTS_FILE}" ;;
    esac
    [ -f "${c}" ] && echo "${c}"
    return 0
  fi
  # Projeto moderno (pyproject.toml com grupo): pip install . --group <grupo>; sem arquivo de requisitos.
  if pyproject_has_group "${SUAP_DIR}" "${SUAP_PIP_GROUP:-prod}"; then
    return 0
  fi
  for c in requirements/production.txt requirements/prod.txt requirements.txt; do
    if [ -f "${SUAP_DIR}/${c}" ]; then
      echo "${SUAP_DIR}/${c}"
      return 0
    fi
  done
}

_upd_uv_path() {
  command -v uv &> /dev/null && return 0
  local d
  for d in "${HOME}/.cargo/bin" "${HOME}/.local/bin" /root/.cargo/bin /root/.local/bin; do
    if [ -x "${d}/uv" ]; then
      export PATH="${d}:${PATH}"
      return 0
    fi
  done
}

# _upd_deps(): instala dependências conforme o gerenciador resolvido. Retorna 1 em falha.
_upd_deps() {
  msg_action "Atualizando dependências Python (${_UPD_PKG})..."
  if [ "${_UPD_PKG}" = "uv" ]; then
    _upd_uv_path
    export UV_PROJECT_ENVIRONMENT="${VENV_DIR}"
    if [ -f "${SUAP_DIR}/pyproject.toml" ]; then
      _upd_do uv sync --group prod
    else
      _upd_do uv pip install --python "${VENV_DIR}/bin/python" -r "${_UPD_REQ}"
    fi
  elif [ -z "${_UPD_REQ}" ]; then
    # pyproject.toml com [dependency-groups]: pip install . --group <grupo> (pip >= 25.1)
    (cd "${SUAP_DIR}" && _upd_do "${VENV_DIR}/bin/python" -m pip install . --group "${SUAP_PIP_GROUP:-prod}")
  else
    _upd_do "${VENV_DIR}/bin/python" -m pip install -r "${_UPD_REQ}"
  fi
}

_upd_fix_perms() {
  echo ""
  msg_action "Corrigindo permissões de acesso aos arquivos..."
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: chown -R www-data:www-data ${SUAP_DIR} ${BASE_DIR}/logs ${VENV_DIR}"
    return 0
  fi
  ensure_www_data_uid_gid
  chown -R www-data:www-data "${SUAP_DIR}"
  chown -R www-data:www-data "${BASE_DIR}/logs"
  chown -R www-data:www-data "${VENV_DIR}"
}

# _upd_flower_sig: assinatura das dependências que o Flower carrega (vazia se pip não estiver no venv).
_upd_flower_sig() {
  "${VENV_DIR}/bin/python" -m pip list --format=freeze 2> /dev/null \
    | grep -iE '^(flower|celery|kombu|tornado|redis|billiard|vine|humanize|prometheus[-_]client)==' | sort | tr '\n' ' ' || true
}
# _upd_check_hook(arquivo): executável, e (como root) do root e sem escrita para grupo/outros.
_upd_check_hook() {
  local h="${1}" var="${2:-hook}" mode
  if [ ! -f "${h}" ] || [ ! -x "${h}" ]; then
    msg_error "Hook ${h} não existe ou não é executável (${var})."
    return 1
  fi
  mode="$(stat -c %a "${h}" 2> /dev/null || echo 777)"
  if [ $((8#${mode} & 8#022)) -ne 0 ]; then
    msg_error "Hook ${h} (${var}) é gravável por grupo/outros (modo ${mode}); ele roda como root. Corrija: chmod go-w ${h}"
    return 1
  fi
  if [ "${EUID}" -eq 0 ] && [ "$(stat -c %u "${h}" 2> /dev/null)" != "0" ]; then
    msg_error "Hook ${h} (${var}) não pertence ao root; ele roda como root. Corrija: chown root ${h}"
    return 1
  fi
}
# _upd_run_hook(arquivo): executa no SUAP_DIR com variáveis da atualização; em --dry-run só mostra.
_upd_run_hook() {
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: hook ${1}"
    return 0
  fi
  (
    cd "${SUAP_DIR}" || exit 1
    SUAP_UPDATE_ROLE="${SUAP_NODE_ROLE:-}" SUAP_UPDATE_OLD_COMMIT="${_UPD_OLD:-}" \
      SUAP_UPDATE_NEW_COMMIT="$(git rev-parse HEAD 2> /dev/null)" "${1}" < /dev/null
  )
}
_upd_doctor() {
  [ "${_UPD_NO_DOCTOR}" = "1" ] && return 0
  echo ""
  if [ "${_UPD_DRY}" = "1" ]; then
    echo "DRY-RUN: doctor --no-fetch"
    return 0
  fi
  msg_action "Executando doctor..."
  bash "${SCRIPT_DIR}/lib/cmd-doctor.sh" --no-fetch || msg_error "O doctor reportou problemas. Revise a saída acima."
}

_upd_status() {
  [ "${_UPD_DRY}" = "1" ] && return 0
  echo ""
  msg_action "Status dos serviços:"
  supervisorctl status
}

_upd_rollback() {
  local commit branch
  commit="$(_upd_state_get commit)"
  branch="$(_upd_state_get branch)"
  if [ -z "${commit}" ]; then
    msg_error "Nenhum estado de rollback encontrado em $(_upd_state_file). Execute uma atualização antes."
    exit 1
  fi
  if [ -n "$(git status --porcelain)" ]; then
    msg_error "Há alterações locais não commitadas em ${SUAP_DIR}. Resolva-as antes do rollback."
    exit 1
  fi
  msg_action "Rollback para o commit ${commit}${branch:+ (branch ${branch})}"
  _upd_stop
  _UPD_OLD=""
  _upd_restore_code "${commit}" "${branch}" || _upd_fail "Falha ao restaurar o código."
  _upd_deps || _upd_fail "Falha na atualização de dependências Python."
  _upd_fix_perms
  msg_action "Reiniciando serviços..."
  _upd_start
  _upd_status
  echo ""
  msg_action "Rollback concluído."
  echo "ATENÇÃO: as migrações do banco NÃO foram revertidas."
  _upd_doctor
}

suap_update_main() {
  local arg orig_args=("$@")
  while [ $# -gt 0 ]; do
    arg="${1}"
    case "${arg}" in
      -h | --help)
        _upd_usage
        return 0
        ;;
      --yes) _UPD_YES=1 ;;
      --dry-run) _UPD_DRY=1 ;;
      --no-doctor) _UPD_NO_DOCTOR=1 ;;
      --rollback) _UPD_ROLLBACK=1 ;;
      --migrate) _UPD_F_MIGRATE=yes ;;
      --no-migrate) _UPD_F_MIGRATE=no ;;
      --collectstatic) _UPD_F_COLLECT=yes ;;
      --no-collectstatic) _UPD_F_COLLECT=no ;;
      --sync-permissions) _UPD_F_SYNC=yes ;;
      --no-sync-permissions) _UPD_F_SYNC=no ;;
      --restart-flower) _UPD_RESTART_FLOWER=1 ;;
      --no-hooks) _UPD_NO_HOOKS=1 ;;
      --force) _UPD_FORCE=1 ;;
      --ref)
        if [ $# -lt 2 ]; then
          msg_error "--ref requer um valor (tag ou branch)."
          exit 1
        fi
        _UPD_REF="${2}"
        shift
        ;;
      *)
        msg_error "Opção desconhecida: ${arg}"
        _upd_usage
        exit 1
        ;;
    esac
    shift
  done

  require_env_file "${SUAP_SETUP_ENV_FILE}"
  load_env_file "${SUAP_SETUP_ENV_FILE}"
  : "${BASE_DIR:=/opt}"
  : "${SUAP_DIR:=$BASE_DIR/suap}"
  : "${VENV_DIR:=$BASE_DIR/venv}"

  # Elevar para root (dry-run e o hook de teste não precisam)
  if [ "${EUID}" -ne 0 ] && [ "${_UPD_DRY}" != "1" ] && [ "${SUAP_SETUP_NO_SUDO:-}" != "1" ]; then
    msg_action "Elevando permissões com sudo..."
    exec sudo bash "$0" "${orig_args[@]+"${orig_args[@]}"}"
  fi

  local role="${SUAP_NODE_ROLE:-}" prog
  if [ -n "${role}" ]; then
    if ! suap_role_valid "${role}"; then
      msg_error "SUAP_NODE_ROLE inválido: ${role}"
      exit 1
    fi
    case "${role}" in
      nginx | redis)
        msg_error "O papel '${role}' não tem código do SUAP para atualizar. Use: suap-setup doctor"
        exit 1
        ;;
    esac
    while IFS= read -r prog; do
      [ -n "${prog}" ] && _UPD_PROGRAMS+=("${prog}")
    done < <(suap_role_programs "${role}")
    # O Flower não carrega o código do SUAP: só é reiniciado se as dependências dele mudarem (ou com --restart-flower).
    if [ "${_UPD_RESTART_FLOWER}" != "1" ] && [ "${SUAP_UPDATE_RESTART_FLOWER:-}" != "yes" ]; then
      local kept=()
      for prog in "${_UPD_PROGRAMS[@]+"${_UPD_PROGRAMS[@]}"}"; do
        if [ "${prog}" = "celery_flower" ]; then _UPD_FLOWER_SKIPPED=1; else kept+=("${prog}"); fi
      done
      _UPD_PROGRAMS=("${kept[@]+"${kept[@]}"}")
    fi
  fi

  export BASE_DIR SUAP_DIR VENV_DIR
  if [ ! -d "${SUAP_DIR}" ]; then
    msg_error "Diretório do SUAP não encontrado: ${SUAP_DIR}"
    exit 1
  fi
  cd "${SUAP_DIR}" || exit 1

  [ "${_UPD_DRY}" = "1" ] && msg_action "Modo --dry-run: nada será alterado."

  _UPD_PKG="$(detect_pkg_manager "${VENV_DIR}")"
  if [ -z "${_UPD_PKG}" ]; then
    msg_error "Não foi possível identificar o gerenciador de pacotes (pip/uv): venv ausente em ${VENV_DIR}."
    msg_error "Defina SUAP_PYTHON_PKG=pip (ou uv) no .env ou rode: suap-setup configure"
    exit 1
  fi
  _UPD_REQ="$(_upd_requirements_file)"
  if [ "${_UPD_PKG}" = "pip" ] && [ -z "${_UPD_REQ}" ]; then
    if pyproject_has_group "${SUAP_DIR}" "${SUAP_PIP_GROUP:-prod}"; then
      if ! pip_supports_groups "${VENV_DIR}/bin/python"; then
        msg_error "O pip do venv é anterior à 25.1 e não suporta 'pip install . --group ${SUAP_PIP_GROUP:-prod}'."
        msg_error "Atualize com: ${VENV_DIR}/bin/python -m pip install -U pip"
        exit 1
      fi
    else
      msg_error "Nenhum arquivo de requisitos nem grupo '${SUAP_PIP_GROUP:-prod}' em pyproject.toml encontrado em ${SUAP_DIR}."
      msg_error "Defina SUAP_REQUIREMENTS_FILE (ou SUAP_PIP_GROUP) no .env."
      exit 1
    fi
  fi
  if [ "${_UPD_PKG}" = "uv" ] && [ ! -f "${SUAP_DIR}/pyproject.toml" ] && [ -z "${_UPD_REQ}" ]; then
    msg_error "Não foi encontrado o pyproject.toml nem arquivo de requisitos em ${SUAP_DIR}"
    exit 1
  fi

  if [ "${_UPD_ROLLBACK}" = "1" ]; then
    _upd_rollback
    return 0
  fi

  local hook="${SUAP_UPDATE_POST_COLLECTSTATIC_HOOK:-}" hook_code="${SUAP_UPDATE_POST_CODE_HOOK:-}"
  if [ "${_UPD_NO_HOOKS}" = "1" ]; then
    hook=""
    hook_code=""
  fi
  if [ -n "${hook}" ]; then
    _upd_check_hook "${hook}" SUAP_UPDATE_POST_COLLECTSTATIC_HOOK || exit 1
  fi
  if [ -n "${hook_code}" ]; then
    _upd_check_hook "${hook_code}" SUAP_UPDATE_POST_CODE_HOOK || exit 1
  fi
  local do_migrate do_collect do_sync gate=1
  case "${role}" in celery) gate=0 ;; esac
  if [ "${gate}" = "1" ]; then
    do_migrate="$(_upd_choice "${_UPD_F_MIGRATE}" "${SUAP_UPDATE_MIGRATE:-}" n "Executar migrate (python manage.py migrate)?")"
    do_collect="$(_upd_choice "${_UPD_F_COLLECT}" "${SUAP_UPDATE_COLLECTSTATIC:-}" s "Executar collectstatic (python manage.py collectstatic --noinput)?")"
    do_sync="$(_upd_choice "${_UPD_F_SYNC}" "${SUAP_UPDATE_SYNC_PERMISSIONS:-}" n "Executar sync_permissions (python manage.py sync_permissions)?")"
  else
    do_migrate=no
    do_collect="$(_upd_choice "${_UPD_F_COLLECT}" "${SUAP_UPDATE_COLLECTSTATIC:-}" n "Executar collectstatic (python manage.py collectstatic --noinput)?")"
    if [ "${_UPD_F_MIGRATE}" = "yes" ] || [ "${_UPD_F_SYNC}" = "yes" ]; then
      msg_skip "Papel celery: migrate e sync_permissions não se aplicam (rode-os na VM app)."
    fi
    do_sync=no
  fi

  if [ "${_UPD_DRY}" != "1" ]; then
    # Antes de parar qualquer serviço: se a chave SSH tem senha, ela é pedida agora (uma vez).
    trap git_ssh_cleanup EXIT
    git_ssh_prepare 1 || exit 1
  fi
  # Nada a fazer: código já no commit do remoto (evita parar/reiniciar serviços à toa). --force ignora.
  if [ "${_UPD_FORCE}" != "1" ]; then
    if [ "${_UPD_DRY}" != "1" ] && ! git fetch --tags --quiet; then
      msg_error "Falha ao buscar referências (git fetch). Nenhum serviço foi parado."
      exit 1
    fi
    local uptodate=0 target
    if [ -n "${_UPD_REF}" ]; then
      target="$(git rev-parse -q --verify "${_UPD_REF}^{commit}" 2> /dev/null || true)"
      [ -n "${target}" ] && [ "${target}" = "$(git rev-parse HEAD)" ] && uptodate=1
    elif git rev-parse --verify -q '@{u}' > /dev/null 2>&1; then
      [ "$(git rev-list --count 'HEAD..@{u}' 2> /dev/null || echo 1)" = "0" ] && uptodate=1
    fi
    if [ "${uptodate}" = "1" ]; then
      msg_action "O código já está atualizado ($(git rev-parse --short HEAD)). Nada a fazer; nenhum serviço foi tocado."
      echo "Use --force para executar o fluxo completo (dependências, migrate, collectstatic, reinício) mesmo assim."
      exit 0
    fi
  fi
  _UPD_OLD="$(git rev-parse HEAD)"
  _UPD_OLD_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  _upd_save_state "${_UPD_OLD}" "${_UPD_OLD_BRANCH}"

  _upd_stop
  echo ""

  # --- Código ---
  msg_action "Atualizando código-fonte do SUAP..."
  if [ "${_UPD_DRY}" = "1" ]; then
    if [ -n "${_UPD_REF}" ]; then
      echo "DRY-RUN: git fetch --tags && git checkout ${_UPD_REF}"
    else
      echo "DRY-RUN: git pull"
      if git rev-parse --verify -q '@{u}' > /dev/null; then
        echo "Commits pendentes (referências já buscadas):"
        git log --oneline 'HEAD..@{u}'
      else
        msg_skip "Referências remotas não buscadas; não é possível listar os commits pendentes."
      fi
    fi
  elif [ -n "${_UPD_REF}" ]; then
    git fetch --tags || _upd_fail "Falha ao buscar referências (git fetch)."
    git checkout "${_UPD_REF}" || _upd_fail "Falha ao trocar para ${_UPD_REF} (git checkout)."
    if git symbolic-ref -q HEAD > /dev/null; then
      git pull || _upd_fail "Falha ao atualizar o código (git pull)."
    fi
  else
    git pull || _upd_fail "Falha ao atualizar o código (git pull)."
  fi

  # --- Dependências ---
  local sig_before="" sig_after=""
  [ "${_UPD_DRY}" = "1" ] || sig_before="$(_upd_flower_sig)"
  _upd_deps || _upd_fail "Falha na atualização de dependências Python."
  [ "${_UPD_DRY}" = "1" ] || sig_after="$(_upd_flower_sig)"

  if [ "${_UPD_DRY}" != "1" ]; then
    echo ""
    msg_action "Commits aplicados:"
    git log --oneline "${_UPD_OLD}..HEAD"
  fi
  if [ -n "${hook_code}" ]; then
    msg_action "Executando hook pós-código: ${hook_code}"
    if ! _upd_run_hook "${hook_code}"; then
      msg_error "O hook ${hook_code} falhou."
      if [ "${_UPD_YES}" = "1" ] || ! ask_yes_no "Deseja continuar mesmo assim?" n; then
        _upd_fail "Abortando."
      fi
    fi
  fi

  # --- migrate / collectstatic / sync_permissions ---
  if [ "${gate}" = "0" ]; then
    msg_skip "Papel celery: migrate e sync_permissions não se aplicam (rode-os na VM app); collectstatic só se configurado."
  fi
  local py="${VENV_DIR}/bin/python"
  if [ "${do_migrate}" = "yes" ]; then
    msg_action "Executando migrate..."
    if ! _upd_do "${py}" manage.py migrate; then
      msg_error "O migrate falhou! O banco pode estar em estado inconsistente."
      if [ "${_UPD_YES}" = "1" ] || ! ask_yes_no "Deseja continuar mesmo assim?" n; then
        _upd_fail "Abortando."
      fi
    fi
  elif [ "${gate}" = "1" ]; then
    msg_skip "Migrate pulado (padrão: use --migrate, ou SUAP_UPDATE_MIGRATE=yes na VM que aplica as migrations)."
  fi
  if [ "${do_collect}" = "yes" ]; then
    msg_action "Executando collectstatic..."
    if ! _upd_do "${py}" manage.py collectstatic --noinput; then
      msg_error "O collectstatic falhou."
      if [ "${_UPD_YES}" = "1" ] || ! ask_yes_no "Deseja continuar mesmo assim?" n; then
        _upd_fail "Abortando."
      fi
    elif [ -n "${hook}" ]; then
      msg_action "Executando hook pós-collectstatic: ${hook}"
      if ! _upd_run_hook "${hook}"; then
        msg_error "O hook ${hook} falhou."
        if [ "${_UPD_YES}" = "1" ] || ! ask_yes_no "Deseja continuar mesmo assim?" n; then
          _upd_fail "Abortando."
        fi
      fi
    fi
  else
    [ -n "${hook}" ] && msg_skip "Hook pós-collectstatic não executado (collectstatic pulado)."
    [ "${gate}" = "1" ] && msg_skip "Collectstatic pulado."
  fi
  if [ "${do_sync}" = "yes" ]; then
    msg_action "Executando sync_permissions..."
    _upd_do "${py}" manage.py sync_permissions
  elif [ "${gate}" = "1" ]; then
    msg_skip "sync_permissions pulado."
  fi

  _upd_fix_perms
  msg_action "Reiniciando serviços do Supervisor..."
  _upd_start
  if [ "${_UPD_FLOWER_SKIPPED}" = "1" ]; then
    if [ "${_UPD_DRY}" = "1" ]; then
      msg_skip "celery_flower não é reiniciado (não carrega o código do SUAP); só se as dependências dele mudarem (--restart-flower força)."
    elif [ "${sig_before}" != "${sig_after}" ]; then
      msg_action "Dependências do Flower/Celery mudaram: reiniciando celery_flower..."
      supervisorctl restart celery_flower
    else
      msg_skip "celery_flower não reiniciado (não carrega o código do SUAP; dependências inalteradas)."
    fi
  fi
  _upd_status

  echo ""
  if [ "${_UPD_DRY}" = "1" ]; then
    msg_action "Dry-run concluído: nada foi alterado."
  else
    msg_action "Atualização do SUAP concluída com sucesso!"
    echo "Para voltar ao commit anterior: suap-setup host update --rollback"
  fi
  _upd_doctor
}
