#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/vm-common.sh - Funções compartilhadas para gerenciar VMs de produção
# (doctor, configure, update, adopt). Deve ser carregado com `source`.
# Requer lib/common.sh já carregado (msg_*).

SUAP_VALID_ROLES="app celery app+celery nginx redis"

# suap_role_valid(role): retorna 0 se o papel é conhecido.
suap_role_valid() {
  case "${1:-}" in
    app | celery | app+celery | nginx | redis) return 0 ;;
    *) return 1 ;;
  esac
}

# suap_role_programs(role): programas do Supervisor do papel (um por linha).
suap_role_programs() {
  case "${1:-}" in
    app) echo "suap" ;;
    celery) printf '%s\n' celery_worker celery_beat celery_flower ;;
    app+celery) printf '%s\n' suap celery_worker celery_beat celery_flower ;;
    *) return 0 ;;
  esac
}

# file_readable_by(usuario, arquivo): 0 se o usuário consegue ler o arquivo (dono/grupo/outros; root sempre).
file_readable_by() {
  local u="${1}" f="${2}" owner group mode g
  [ -e "${f}" ] || return 1
  [ "${u}" = "root" ] && return 0
  owner="$(stat -c %U "${f}" 2> /dev/null)"
  group="$(stat -c %G "${f}" 2> /dev/null)"
  mode=$((8#$(stat -c %a "${f}" 2> /dev/null || echo 0)))
  if [ "${owner}" = "${u}" ]; then
    [ $((mode & 0400)) -ne 0 ]
    return
  fi
  for g in $(id -nG "${u}" 2> /dev/null); do
    if [ "${g}" = "${group}" ]; then
      [ $((mode & 0040)) -ne 0 ]
      return
    fi
  done
  [ $((mode & 0004)) -ne 0 ]
}
# supervisor_conf_user(arquivo.conf): valor de user= (vazio se não houver).
supervisor_conf_user() {
  sed -nE 's/^[[:space:]]*user[[:space:]]*=[[:space:]]*([A-Za-z0-9_.-]+).*/\1/p' "${1}" 2> /dev/null | head -n 1
}
# mask_secret(valor): imprime **** para valores não vazios.
mask_secret() {
  if [ -n "${1:-}" ]; then
    echo "****"
  fi
}

# mask_url(url): oculta a senha em esquemas ://user:senha@host.
mask_url() {
  printf '%s\n' "${1:-}" | sed -E 's#(://[^:/@]*):[^@/]*@#\1:****@#'
}

# env_set_var(arquivo, CHAVE, VALOR)
# Substitui a linha CHAVE=... ou acrescenta ao final; preserva o resto do arquivo.
# Cria uma cópia .bak-<timestamp> uma vez por execução e aplica chmod 600.
env_set_var() {
  local file="${1}" key="${2}" value="${3}"
  local tmp found=0 line
  if [ -f "${file}" ] && [ -z "${SUAP_ENV_BACKUP_DONE:-}" ]; then
    cp -p "${file}" "${file}.bak-$(date +%Y%m%d%H%M%S)"
    SUAP_ENV_BACKUP_DONE=1
  fi
  if [ ! -f "${file}" ]; then
    : > "${file}"
    SUAP_ENV_BACKUP_DONE=1 # arquivo novo: nada a copiar
  fi
  tmp="$(mktemp "${file}.XXXXXX")"
  while IFS= read -r line || [ -n "${line}" ]; do
    if [ "${line%%=*}" = "${key}" ] && [[ "${line}" == *=* ]]; then
      if [ "${found}" = "0" ]; then
        printf '%s=%s\n' "${key}" "${value}" >> "${tmp}"
        found=1
      fi
    else
      printf '%s\n' "${line}" >> "${tmp}"
    fi
  done < "${file}"
  [ "${found}" = "1" ] || printf '%s=%s\n' "${key}" "${value}" >> "${tmp}"
  chmod 600 "${tmp}"
  mv "${tmp}" "${file}"
}

# render_supervisor_conf(arquivo-conf, base_dir, suap_dir)
# Imprime o .conf do projeto com os mesmos seds do suap-prod.sh.
render_supervisor_conf() {
  local src="${1}" base="${2}" suap="${3}"
  sed -e "s|/opt/scripts|${base}/scripts|g" \
    -e "s|/opt/suap|${suap}|g" \
    -e "s|/opt/logs|${base}/logs|g" "${src}"
}

# detect_pkg_manager(venv_dir): ecoa uv | pip | vazio.
# SUAP_PYTHON_PKG tem prioridade; senão, pyvenv.cfg com "uv =" indica uv.
detect_pkg_manager() {
  local venv="${1:-}"
  case "${SUAP_PYTHON_PKG:-}" in
    pip | uv)
      echo "${SUAP_PYTHON_PKG}"
      return 0
      ;;
  esac
  if [ -f "${venv}/pyvenv.cfg" ] && grep -Eq '^[[:space:]]*uv[[:space:]]*=' "${venv}/pyvenv.cfg"; then
    echo "uv"
  elif [ -x "${venv}/bin/pip" ] || [ -x "${venv}/bin/python" ]; then
    echo "pip"
  fi
}

# pyproject_has_group(suap_dir, grupo): 0 se o pyproject.toml declara o grupo em [dependency-groups].
pyproject_has_group() {
  local f="${1:-}/pyproject.toml" g="${2:-prod}"
  [ -f "${f}" ] || return 1
  awk -v g="${g}" '
    /^\[/ { in_dg = ($0 == "[dependency-groups]"); next }
    in_dg && $0 ~ "^[[:space:]]*\"?" g "\"?[[:space:]]*=" { found = 1 }
    END { exit found ? 0 : 1 }' "${f}"
}

# pip_supports_groups(python): 0 se o pip do venv é >= 25.1 (suporta --group).
pip_supports_groups() {
  local v maj min
  v="$("${1:-python3}" -m pip --version 2> /dev/null | sed -E 's/^pip ([0-9]+)\.([0-9]+).*/\1 \2/')"
  maj="${v%% *}"
  min="${v##* }"
  case "${maj}${min}" in '' | *[!0-9]*) return 1 ;; esac
  [ "${maj}" -gt 25 ] || { [ "${maj}" -eq 25 ] && [ "${min}" -ge 1 ]; }
}

# git_ssh_prepare(interativo): prepara o acesso SSH ao git sem nunca guardar a senha da chave.
#   SUAP_GIT_SSH_KEY: caminho da chave privada (opcional; legível pelo root).
#   interativo=1: com SUAP_GIT_SSH_KEY, inicia um ssh-agent temporário e roda ssh-add, que pede a
#                 senha da chave no terminal uma única vez; o agente é encerrado ao sair (git_ssh_cleanup).
#   interativo=0: nunca pergunta nada (BatchMode); só funciona se a chave não tem senha ou já está em um agente.
# Sem SUAP_GIT_SSH_KEY no modo interativo, o ssh usa as chaves/agente padrão e pede a senha no terminal.
_GIT_AGENT_PID=""
git_ssh_prepare() {
  local interactive="${1:-0}" key="${SUAP_GIT_SSH_KEY:-}" cmd
  if [ -n "${key}" ] && [ ! -r "${key}" ]; then
    msg_error "SUAP_GIT_SSH_KEY não legível: ${key}"
    return 1
  fi
  if [ "${interactive}" != "1" ]; then
    export GIT_TERMINAL_PROMPT=0
    cmd="ssh -o BatchMode=yes"
    [ -n "${key}" ] && cmd="${cmd} -i ${key} -o IdentitiesOnly=yes"
    export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-${cmd}}"
    return 0
  fi
  [ -n "${key}" ] || return 0
  if ! command -v ssh-agent > /dev/null 2>&1 || ! command -v ssh-add > /dev/null 2>&1; then
    msg_error "ssh-agent/ssh-add não encontrados (instale o openssh-client)."
    return 1
  fi
  if [ ! -t 0 ] && [ -z "${SSH_ASKPASS:-}" ]; then
    msg_error "A chave SSH (${key}) pode exigir senha, mas não há terminal. Rode em um terminal interativo."
    return 1
  fi
  eval "$(ssh-agent -s)" > /dev/null
  _GIT_AGENT_PID="${SSH_AGENT_PID:-}"
  msg_action "Informe a senha da chave SSH (usada só nesta execução): ${key}"
  if ! ssh-add "${key}"; then
    git_ssh_cleanup
    msg_error "Não foi possível carregar a chave SSH ${key}."
    return 1
  fi
  export GIT_SSH_COMMAND="ssh -i ${key} -o IdentitiesOnly=yes"
}
git_ssh_cleanup() {
  if [ -n "${_GIT_AGENT_PID}" ]; then
    kill "${_GIT_AGENT_PID}" > /dev/null 2>&1 || true
    _GIT_AGENT_PID=""
  fi
}

# ask_yes_no(pergunta, padrão[s|n]): retorna 0 para sim. Sem tty usa o padrão.
ask_yes_no() {
  local prompt="${1}" def="${2:-n}" ans
  if [ ! -t 0 ]; then
    [ "${def}" = "s" ]
    return
  fi
  read -r -p "${prompt} [${def}]: " ans
  ans="${ans:-${def}}"
  case "${ans}" in
    s | S | y | Y | sim | yes) return 0 ;;
    *) return 1 ;;
  esac
}
