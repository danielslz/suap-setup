#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -u
# lib/cmd-doctor.sh - suap-setup doctor [--role R] [--mode native|docker] [--no-fetch]
# Diagnóstico somente leitura de uma VM de produção (ou do modo Docker).
# Único efeito colateral: `git fetch` (atualiza refs remotas); use --no-fetch para evitar.
LIB_DOCTOR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${LIB_DOCTOR}/common.sh"
# shellcheck source=lib/vm-common.sh
source "${LIB_DOCTOR}/vm-common.sh"
# shellcheck source=lib/vm-detect.sh
source "${LIB_DOCTOR}/vm-detect.sh"

_DOC_OK=0
_DOC_WARN=0
_DOC_FAIL=0
_ok() { echo "  ${GREEN}[OK]${NO_COLOR}   $1"; _DOC_OK=$((_DOC_OK + 1)); }
_warn() { echo "  ${YELLOW}[WARN]${NO_COLOR} $1"; _DOC_WARN=$((_DOC_WARN + 1)); }
_fail() { echo "  ${RED}[FAIL]${NO_COLOR} $1"; _DOC_FAIL=$((_DOC_FAIL + 1)); }
_section() { echo ""; echo "$1"; }

usage() {
  echo "Uso: suap-setup doctor [opções]"
  echo "  --role R           app | celery | app+celery | nginx | redis (padrão: SUAP_NODE_ROLE do .env)"
  echo "  --mode M           native | docker (padrão: SUAP_NODE_MODE do .env, ou native)"
  echo "  --ask-key          Pede a senha da chave SSH (SUAP_GIT_SSH_KEY) para o git fetch; sem isso o doctor nunca pergunta"
  echo "  --check-db         Papéis com app: roda 'manage.py migrate --check' (acesso ao banco e migrations pendentes)"
  echo "  --no-fetch         Não executa 'git fetch' (único efeito colateral do doctor:"
  echo "                     atualiza as referências remotas do repositório do SUAP)"
  echo "  -h, --help         Mostra esta ajuda"
  echo "Somente leitura: não altera .env, Supervisor, pacotes nem código. Sai com 1 se houver FAIL."
}

# _doc_env_get(arquivo, chave): valor do .env sem executá-lo; expande ${BASE_DIR}/${SUAP_DIR}.
_doc_env_get() {
  local v
  v="$(grep -E "^[[:space:]]*$2=" "$1" 2> /dev/null | tail -n 1 | cut -d= -f2-)"
  v="${v%\"}"
  v="${v#\"}"
  v="${v%\'}"
  v="${v#\'}"
  v="${v//\$\{BASE_DIR\}/${DOC_BASE_DIR:-}}"
  v="${v//\$\{SUAP_DIR\}/${DOC_SUAP_DIR:-}}"
  printf '%s' "${v}"
}

# _doc_tcp(host, porta): conexão TCP com timeout curto.
_doc_tcp() {
  if command -v timeout > /dev/null 2>&1; then
    timeout 3 bash -c "exec 3<>/dev/tcp/$1/$2" 2> /dev/null
  else
    (exec 3<> "/dev/tcp/$1/$2") 2> /dev/null
  fi
}

_doc_common() {
  _section "Sistema"
  local osid="" osver=""
  if [ -f "${SUAP_DETECT_ROOT:-}/etc/os-release" ]; then
    osid="$(. "${SUAP_DETECT_ROOT:-}/etc/os-release" && echo "${ID:-}")"
    osver="$(. "${SUAP_DETECT_ROOT:-}/etc/os-release" && echo "${VERSION_ID:-}")"
  fi
  if [ "${osid}" = "ubuntu" ]; then
    _ok "Ubuntu ${osver}"
  elif [ -n "${osid}" ]; then
    _warn "Distribuição ${osid} ${osver} (o ambiente de referência é Ubuntu 22.04)"
  else
    _warn "Não foi possível identificar a distribuição (/etc/os-release)"
  fi
  if [ -f "${ENV_FILE}" ]; then
    _ok ".env encontrado: ${ENV_FILE}"
    local perm
    perm="$(stat -c '%a' "${ENV_FILE}" 2> /dev/null || echo "")"
    case "${perm}" in
      600 | 400) _ok ".env com permissão ${perm}" ;;
      "") _warn "Não foi possível ler a permissão do .env" ;;
      *) _warn ".env com permissão ${perm} (recomendado 600, contém segredos)" ;;
    esac
  else
    _fail ".env não encontrado em ${ENV_FILE} (rode: suap-setup menu)"
  fi
  if [ -n "${ROLE}" ]; then
    if suap_role_valid "${ROLE}"; then
      _ok "Papel da VM: ${ROLE}"
    else
      _fail "Papel inválido: ${ROLE} (use: ${SUAP_VALID_ROLES})"
    fi
  elif [ "${MODE}" != "docker" ]; then
    _warn "SUAP_NODE_ROLE não definido; informe --role ou rode 'suap-setup configure'"
  fi
}

# _doc_fetch(cmd...): roda o fetch e, se falhar, mostra a 1ª linha do erro (sem segredos de URL).
_doc_fetch() {
  local err hint=""
  if err="$("$@" 2>&1 < /dev/null)"; then return 0; fi
  [ "${ASK_KEY:-0}" = "1" ] || hint=" Chave com senha? Use --ask-key (ou SUAP_GIT_SSH_KEY no .env)."
  err="$(printf '%s' "${err}" | head -n 1 | sed -E 's#(://)[^@/ ]*@#\1***@#')"
  _warn "git fetch falhou (rede/credenciais? o doctor usa o usuário atual: ${USER:-$(id -un)}): ${err:-sem detalhes}.${hint}"
}
_doc_git() {
  _section "Código do SUAP (${DOC_SUAP_DIR})"
  if [ ! -d "${DOC_SUAP_DIR}" ]; then
    _fail "SUAP_DIR não existe: ${DOC_SUAP_DIR}"
    return 0
  fi
  if ! command -v git > /dev/null 2>&1; then
    _fail "git não instalado"
    return 0
  fi
  if ! git -C "${DOC_SUAP_DIR}" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    _fail "${DOC_SUAP_DIR} não é um repositório git acessível (verifique dono / safe.directory)"
    return 0
  fi
  local branch head dirty
  branch="$(git -C "${DOC_SUAP_DIR}" rev-parse --abbrev-ref HEAD 2> /dev/null)"
  head="$(git -C "${DOC_SUAP_DIR}" rev-parse --short HEAD 2> /dev/null)"
  _ok "Repositório git: ${branch} @ ${head}"
  if [ -n "${DOC_GIT_BRANCH}" ] && [ "${branch}" != "${DOC_GIT_BRANCH}" ]; then
    _warn "Branch atual (${branch}) difere de SUAP_GIT_BRANCH (${DOC_GIT_BRANCH})"
  fi
  dirty="$(git -C "${DOC_SUAP_DIR}" status --porcelain 2> /dev/null | wc -l | tr -d ' ')"
  if [ "${dirty}" = "0" ]; then
    _ok "Árvore de trabalho limpa"
  else
    _warn "Há ${dirty} arquivo(s) alterados/não rastreados (o update com rollback exige árvore limpa)"
  fi
  if [ "${NO_FETCH}" = "1" ]; then
    _warn "git fetch ignorado (--no-fetch): a contagem de commits pendentes pode estar desatualizada"
  elif ! git_ssh_prepare "${ASK_KEY}"; then
    _warn "git fetch não executado (chave SSH indisponível)"
  elif command -v timeout > /dev/null 2>&1; then
    _doc_fetch timeout 30 git -C "${DOC_SUAP_DIR}" fetch --quiet
  else
    _doc_fetch git -C "${DOC_SUAP_DIR}" fetch --quiet
  fi
  local behind
  if behind="$(git -C "${DOC_SUAP_DIR}" rev-list --count 'HEAD..@{u}' 2> /dev/null)"; then
    if [ "${behind}" = "0" ]; then
      _ok "Atualizado em relação ao remoto"
    else
      _warn "${behind} commit(s) pendentes no remoto (suap-setup host update)"
    fi
  else
    _warn "Branch sem upstream configurado"
  fi
}

_doc_python() {
  _section "Python (${DOC_VENV_DIR})"
  if [ ! -x "${DOC_VENV_DIR}/bin/python" ]; then
    _fail "virtualenv não encontrado em ${DOC_VENV_DIR}"
    return 0
  fi
  _ok "Python $("${DOC_VENV_DIR}/bin/python" -c 'import platform;print(platform.python_version())' 2> /dev/null || echo '?')"
  local pkg
  pkg="$(detect_pkg_manager "${DOC_VENV_DIR}")"
  case "${pkg}" in
    uv)
      if command -v uv > /dev/null 2>&1; then
        _ok "Gerenciador de pacotes: uv"
      else
        _warn "Gerenciador de pacotes: uv, mas o comando 'uv' não está no PATH"
      fi
      ;;
    pip) _ok "Gerenciador de pacotes: pip (uv não é necessário)" ;;
    *) _warn "Gerenciador de pacotes não identificado" ;;
  esac
  if [ "${pkg}" != "uv" ]; then
    local f="" c grp="${SUAP_PIP_GROUP:-prod}"
    if pyproject_has_group "${DOC_SUAP_DIR}" "${grp}"; then
      if pip_supports_groups "${DOC_VENV_DIR}/bin/python"; then
        _ok "Dependências: pyproject.toml (pip install . --group ${grp})"
      else
        _warn "pyproject.toml usa grupo '${grp}', mas o pip do venv é anterior à 25.1 (atualize: python -m pip install -U pip)"
      fi
      return 0
    fi
    for c in "${SUAP_REQUIREMENTS_FILE:-}" requirements/production.txt requirements/prod.txt requirements.txt; do
      [ -n "${c}" ] || continue
      case "${c}" in /*) [ -f "${c}" ] && f="${c}" ;; *) [ -f "${DOC_SUAP_DIR}/${c}" ] && f="${DOC_SUAP_DIR}/${c}" ;; esac
      [ -n "${f}" ] && break
    done
    if [ -n "${f}" ]; then
      _ok "Arquivo de dependências: ${f}"
    else
      _warn "Nenhum arquivo de requirements encontrado em ${DOC_SUAP_DIR} (o update com pip exigirá um)"
    fi
  fi
}

# _doc_stale(programa, runner): avisa se o runner (ou o .env que ele lê) foi alterado depois de o processo iniciar.
# Usa só datas: o /proc/<pid>/environ não é confiável (o Celery sobrescreve o título do processo).
_doc_stale() {
  local prog="$1" runner="$2" pid etimes started now f newer="" fmt
  pid="$(supervisorctl pid "${prog}" 2> /dev/null | head -n 1)"
  case "${pid}" in '' | *[!0-9]* | 0) return 0 ;; esac
  etimes="$(ps -o etimes= -p "${pid}" 2> /dev/null | tr -d ' ')"
  case "${etimes}" in '' | *[!0-9]*) return 0 ;; esac
  now="$(date +%s)"
  started=$((now - etimes))
  for f in "${runner}" "${DOC_BASE_DIR}/.env"; do
    [ -f "${f}" ] || continue
    # o .env só importa se o runner o lê
    if [ "${f}" = "${DOC_BASE_DIR}/.env" ] && ! grep -q '\.env' "${runner}" 2> /dev/null; then continue; fi
    if [ "$(stat -c %Y "${f}" 2> /dev/null || echo 0)" -gt "${started}" ]; then
      newer="${newer:+${newer}, }${f}"
    fi
  done
  if [ -n "${newer}" ]; then
    fmt="$(date -d "@${started}" '+%d/%m %H:%M' 2> /dev/null || echo "${started}")"
    _warn "${prog}: ${newer} alterado depois de o processo iniciar (${fmt}); o processo ainda usa a versão antiga. Reinicie: supervisorctl restart ${prog}"
  fi
}
# _doc_programs: lista de programas conforme o papel.
_doc_supervisor() {
  _section "Supervisor"
  local progs prog sdirs f installed rendered rdir src
  progs="$(suap_role_programs "${ROLE}")"
  [ -n "${progs}" ] || return 0
  if command -v supervisorctl > /dev/null 2>&1; then
    _ok "supervisorctl instalado"
  else
    _fail "supervisorctl não encontrado"
  fi
  sdirs="$(vm_detect_supervisor_dirs)"
  rdir="${DOC_BASE_DIR}/scripts"
  for prog in ${progs}; do
    installed=""
    for f in ${sdirs}; do
      [ -f "${f}/${prog}.conf" ] && installed="${f}/${prog}.conf"
    done
    if [ -z "${installed}" ]; then
      _fail "Conf do programa ${prog} não encontrada no Supervisor"
      continue
    fi
    _ok "Conf instalada: ${installed}"
    [ -n "${DOC_SVC_USER:-}" ] || DOC_SVC_USER="$(supervisor_conf_user "${installed}")"
    src="${PROJECT_SUPERVISOR}/${prog}.conf"
    if [ -f "${src}" ]; then
      rendered="$(render_supervisor_conf "${src}" "${DOC_BASE_DIR}" "${DOC_SUAP_DIR}")"
      if [ "${rendered}" = "$(cat "${installed}")" ]; then
        _ok "${prog}.conf idêntica ao modelo do suap-setup"
      else
        _warn "${prog}.conf difere do modelo do suap-setup (diff -u: veja abaixo)"
        diff -u <(printf '%s\n' "${rendered}") "${installed}" | sed -n '3,20p' | sed 's/^/        /'
      fi
    fi
    local cmd
    cmd="$(sed -nE 's/^[[:space:]]*command[[:space:]]*=[[:space:]]*([^ ;]+).*/\1/p' "${installed}" | head -n 1)"
    if [ -n "${cmd}" ] && [ "$(dirname "${cmd}")" != "${rdir}" ]; then
      _warn "${prog}: command aponta para ${cmd}, fora de ${rdir} (suap-setup host adopt corrige)"
    fi
    if [ -n "${cmd}" ] && [ ! -x "${cmd}" ]; then
      _warn "${prog}: runner ${cmd} ausente ou sem permissão de execução"
    fi
    local rsrc="${PROJECT_SUPERVISOR}/run_${prog}.sh"
    if [ -f "${rsrc}" ] && [ -f "${cmd}" ]; then
      if diff -q "${rsrc}" "${cmd}" > /dev/null 2>&1; then
        _ok "Runner $(basename "${cmd}") idêntico ao modelo"
      else
        _warn "Runner $(basename "${cmd}") difere do modelo (diff -u ${rsrc} ${cmd})"
      fi
    fi
    if command -v supervisorctl > /dev/null 2>&1; then
      local st
      st="$(supervisorctl status "${prog}" 2> /dev/null | head -n 1)"
      case "${st}" in
        *RUNNING*)
          _ok "Programa ${prog}: RUNNING"
          _doc_stale "${prog}" "${cmd}"
          ;;
        "") _warn "Programa ${prog}: status indisponível (permissão/supervisord parado?)" ;;
        *) _fail "Programa ${prog}: ${st}" ;;
      esac
    fi
  done
  local u
  while IFS=$'\t' read -r _ u _ _; do
    [ -n "${u}" ] && _warn "Unidade systemd ${u} encontrada: pode duplicar o Supervisor"
  done < <(vm_detect_systemd)
  if [ -d "${DOC_BASE_DIR}/logs" ]; then
    _ok "Diretório de logs: ${DOC_BASE_DIR}/logs"
  else
    _warn "Diretório de logs ausente: ${DOC_BASE_DIR}/logs"
  fi
  if [ -f "${DOC_BASE_DIR}/.env" ]; then
    _ok ".env dos runners: ${DOC_BASE_DIR}/.env"
    local svc_user="${DOC_SVC_USER:-www-data}"
    if id "${svc_user}" > /dev/null 2>&1 && ! file_readable_by "${svc_user}" "${DOC_BASE_DIR}/.env"; then
      _warn "${DOC_BASE_DIR}/.env não é legível pelo usuário dos runners (${svc_user}): eles usariam só os valores padrão. Corrija: chown root:${svc_user} ${DOC_BASE_DIR}/.env && chmod 640 ${DOC_BASE_DIR}/.env (ou rode host adopt)"
    fi
  else
    _warn "Runners leem ${DOC_BASE_DIR}/.env, que não existe (suap-setup host adopt copia)"
  fi
}

_doc_app() {
  _section "Gunicorn"
  if [ -x "${DOC_VENV_DIR}/bin/gunicorn" ]; then
    _ok "gunicorn instalado no virtualenv"
  else
    _fail "gunicorn não encontrado em ${DOC_VENV_DIR}/bin"
  fi
  if _doc_tcp 127.0.0.1 8000; then
    _ok "Gunicorn respondendo em 127.0.0.1:8000"
  else
    _warn "Nada escutando em 127.0.0.1:8000"
  fi
  [ "${CHECK_DB}" = "1" ] && _doc_migrations
}
# _doc_migrations: 'manage.py migrate --check' (somente leitura): acesso ao banco e migrations pendentes.
_doc_migrations() {
  local out rc
  if [ ! -f "${DOC_SUAP_DIR}/manage.py" ] || [ ! -x "${DOC_VENV_DIR}/bin/python" ]; then
    _warn "Não foi possível verificar migrations (manage.py ou python do venv ausente)"
    return 0
  fi
  out="$(cd "${DOC_SUAP_DIR}" && timeout 120 "${DOC_VENV_DIR}/bin/python" manage.py migrate --check 2>&1 < /dev/null)"
  rc=$?
  if [ "${rc}" -eq 0 ]; then
    _ok "Banco acessível e sem migrations pendentes"
  elif [ "${rc}" -eq 124 ]; then
    _warn "migrate --check excedeu 120 s (banco inacessível ou lento?)"
  elif printf '%s' "${out}" | grep -qiE 'traceback|error|exception'; then
    _warn "migrate --check falhou: $(printf '%s' "${out}" | grep -iE 'error|exception' | tail -n 1 | cut -c1-160)"
  else
    _warn "Há migrations pendentes (aplique com: suap-setup host update --migrate, em apenas uma VM app)"
  fi
}

_doc_celery() {
  _section "Celery"
  local b
  if [ -x "${DOC_VENV_DIR}/bin/celery" ]; then
    _ok "celery instalado no virtualenv"
  else
    _fail "celery não encontrado em ${DOC_VENV_DIR}/bin"
  fi
  # Flower é um subcomando do celery ('celery flower'), não um executável próprio.
  if "${DOC_VENV_DIR}/bin/python" -c 'import flower' > /dev/null 2>&1; then
    _ok "flower instalado no virtualenv (celery flower)"
  else
    _fail "pacote flower não instalado no virtualenv (${DOC_VENV_DIR})"
  fi
  local broker hp host port
  broker="$(_doc_env_get "${ENV_FILE}" CELERY_BROKER_URL)"
  if [ -z "${broker}" ]; then
    _warn "CELERY_BROKER_URL não definido no .env"
    return 0
  fi
  hp="$(printf '%s' "${broker}" | sed -E 's#^[a-z]+://([^@/]*@)?([^/]+).*#\2#')"
  host="${hp%%:*}"
  port="${hp##*:}"
  [ "${port}" = "${hp}" ] && port=6379
  if _doc_tcp "${host}" "${port}"; then
    _ok "Broker acessível: ${host}:${port}"
  else
    _fail "Broker inacessível: ${host}:${port}"
  fi
  if [ "${broker}" != "$(mask_url "${broker}")" ]; then
    _ok "Broker com senha (não exibida)"
  fi
}

_doc_nginx() {
  _section "Nginx"
  if ! command -v nginx > /dev/null 2>&1; then
    _fail "nginx não instalado"
    return 0
  fi
  _ok "nginx instalado"
  if nginx -t > /dev/null 2>&1; then
    _ok "nginx -t: configuração válida"
  else
    _warn "nginx -t falhou (configuração inválida ou sem permissão; rode como root)"
  fi
  local k v n=0
  while IFS=$'\t' read -r k v _ _; do
    [ "${k}" = "NGINX_UPSTREAM" ] || continue
    n=$((n + 1))
    if _doc_tcp "${v%%:*}" "${v##*:}"; then
      _ok "Upstream acessível: ${v}"
    else
      _fail "Upstream inacessível: ${v}"
    fi
  done < <(vm_detect_nginx)
  [ "${n}" -gt 0 ] || _warn "Nenhum upstream (server host:porta) encontrado na configuração do nginx"
}

_doc_redis() {
  _section "Redis"
  local k v bind="" port=6379 pw=0
  while IFS=$'\t' read -r k v _ _; do
    case "${k}" in
      REDIS_BIND) bind="${v}" ;;
      REDIS_PORT) port="${v}" ;;
      REDIS_PASSWORD) pw=1 ;;
    esac
  done < <(vm_detect_redis)
  if [ -z "${bind}" ] && [ "${pw}" = "0" ]; then
    _warn "redis.conf não encontrado ou sem bind/requirepass"
  fi
  [ -n "${bind}" ] && _ok "bind: ${bind}"
  if [ "${pw}" = "1" ]; then
    _ok "requirepass definido (senha não exibida)"
  else
    case " ${bind} " in
      *" 127.0.0.1 "* | *" ::1 "*) _warn "requirepass ausente (aceitável apenas se somente local)" ;;
      *) _warn "requirepass ausente e redis acessível pela rede" ;;
    esac
  fi
  if _doc_tcp 127.0.0.1 "${port}"; then
    _ok "Redis escutando na porta ${port}"
  else
    _fail "Redis não responde na porta ${port}"
  fi
}

_doc_docker() {
  _section "Docker (suap_deploy)"
  local script="${LIB_DOCTOR}/../docker/prod/suap-deploy.sh"
  if [ ! -f "${script}" ]; then
    _fail "docker/prod/suap-deploy.sh não encontrado"
    return 0
  fi
  if bash "${script}" check; then
    _ok "suap-deploy.sh check concluído sem falhas"
  else
    _fail "suap-deploy.sh check reportou falhas"
  fi
}

doctor_main() {
  ROLE="" MODE="" NO_FETCH=0 ASK_KEY=0 CHECK_DB=0
  local arg_role="" arg_mode=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --role)
        [ $# -ge 2 ] || { msg_error "--role exige um valor."; exit 1; }
        arg_role="$2"
        shift
        ;;
      --mode)
        [ $# -ge 2 ] || { msg_error "--mode exige um valor."; exit 1; }
        arg_mode="$2"
        shift
        ;;
      --no-fetch) NO_FETCH=1 ;;
      --ask-key) ASK_KEY=1 ;;
      --check-db) CHECK_DB=1 ;;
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
  if [ -n "${arg_mode}" ] && [ "${arg_mode}" != "native" ] && [ "${arg_mode}" != "docker" ]; then
    msg_error "Modo inválido: ${arg_mode} (use native ou docker)."
    exit 1
  fi
  if [ -n "${arg_role}" ] && ! suap_role_valid "${arg_role}"; then
    msg_error "Papel inválido: ${arg_role} (use: ${SUAP_VALID_ROLES})."
    exit 1
  fi
  ENV_FILE="$(suap_setup_resolve_env_file)"
  PROJECT_SUPERVISOR="${LIB_DOCTOR}/../supervisor"
  ROLE="${arg_role:-$(_doc_env_get "${ENV_FILE}" SUAP_NODE_ROLE)}"
  MODE="${arg_mode:-$(_doc_env_get "${ENV_FILE}" SUAP_NODE_MODE)}"
  MODE="${MODE:-native}"
  DOC_BASE_DIR="$(_doc_env_get "${ENV_FILE}" BASE_DIR)"
  DOC_BASE_DIR="${DOC_BASE_DIR:-/opt}"
  DOC_SUAP_DIR="$(_doc_env_get "${ENV_FILE}" SUAP_DIR)"
  DOC_SUAP_DIR="${DOC_SUAP_DIR:-${DOC_BASE_DIR}/suap}"
  DOC_VENV_DIR="$(_doc_env_get "${ENV_FILE}" VENV_DIR)"
  DOC_VENV_DIR="${DOC_VENV_DIR:-${DOC_BASE_DIR}/venv}"
  DOC_GIT_BRANCH="$(_doc_env_get "${ENV_FILE}" SUAP_GIT_BRANCH)"
  SUAP_PYTHON_PKG="${SUAP_PYTHON_PKG:-$(_doc_env_get "${ENV_FILE}" SUAP_PYTHON_PKG)}"
  SUAP_REQUIREMENTS_FILE="${SUAP_REQUIREMENTS_FILE:-$(_doc_env_get "${ENV_FILE}" SUAP_REQUIREMENTS_FILE)}"
  SUAP_PIP_GROUP="${SUAP_PIP_GROUP:-$(_doc_env_get "${ENV_FILE}" SUAP_PIP_GROUP)}"
  SUAP_GIT_SSH_KEY="${SUAP_GIT_SSH_KEY:-$(_doc_env_get "${ENV_FILE}" SUAP_GIT_SSH_KEY)}"
  trap git_ssh_cleanup EXIT

  echo "${GREEN}=== suap-setup doctor (modo: ${MODE}) ===${NO_COLOR}"
  _doc_common
  if [ "${MODE}" = "docker" ]; then
    _doc_docker
  else
    case "${ROLE}" in
      app) _doc_git; _doc_python; _doc_supervisor; _doc_app ;;
      celery) _doc_git; _doc_python; _doc_supervisor; _doc_celery ;;
      app+celery) _doc_git; _doc_python; _doc_supervisor; _doc_app; _doc_celery ;;
      nginx) _doc_nginx ;;
      redis) _doc_redis ;;
    esac
  fi
  echo ""
  echo "Resumo: ${_DOC_OK} OK, ${_DOC_WARN} WARN, ${_DOC_FAIL} FAIL"
  [ "${_DOC_FAIL}" -eq 0 ]
}

if [ "${SUAP_DOCTOR_SOURCE_ONLY:-0}" != "1" ]; then
  doctor_main "$@"
  exit $?
fi
