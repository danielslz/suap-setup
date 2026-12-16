#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/common.sh - Funções utilitárias compartilhadas
# Sourced por todos os scripts do suap-setup

# --- Output Colorido ---

GREEN=$(tput setaf 2)
YELLOW=$(tput setaf 3)
RED=$(tput setaf 1)
NO_COLOR=$(tput sgr0)

# msg_action(mensagem)
# Exibe mensagem em verde (ação sendo executada)
msg_action() { echo "${GREEN}>>> $1 ${NO_COLOR}"; }

# msg_skip(mensagem)
# Exibe mensagem em amarelo (etapa já concluída)
msg_skip() { echo "${YELLOW}>>> $1 ${NO_COLOR}"; }

# msg_error(mensagem)
# Exibe mensagem em vermelho (erro)
msg_error() { echo "${RED}ERRO: $1 ${NO_COLOR}"; }

# --- Caminhos de configuração e estado ---
# shellcheck source=lib/paths.sh
source "$(dirname "${BASH_SOURCE[0]}")/paths.sh"
SUAP_SETUP_ENV_FILE="${SUAP_SETUP_ENV_FILE:-$(suap_setup_resolve_env_file)}"
export SUAP_SETUP_ENV_FILE

# --- Gerenciamento do Arquivo .env ---

# require_env_file(env_path)
# Verifica se o .env existe; caso contrário, exibe erro e aborta.
# Usado pelos scripts individuais que NÃO devem iniciar o wizard.
# Exit 1 se o arquivo não existir
require_env_file() {
  local env_path="${1}"

  if [ ! -f "${env_path}" ]; then
    msg_error "Arquivo .env não encontrado em '${env_path}'."
    msg_error "Execute 'suap-setup menu' (ou 'bash setup.sh') primeiro para gerar o arquivo de configuração."
    msg_error "Para ver o caminho esperado do .env: suap-setup config path"
    exit 1
  fi
}

# create_default_env(env_path)
# Cria arquivo .env com valores padrão e comentários descritivos.
# Parâmetros: caminho absoluto onde criar o .env
create_default_env() {
  local env_path="${1}"

  mkdir -p "$(dirname "${env_path}")" 2>/dev/null || true
  cat > "${env_path}" << 'EOF'
# =============================================================
# Configuração centralizada do suap-setup
# Edite este arquivo conforme seu ambiente
# =============================================================

# Versão do Python a ser utilizada
PYTHON_VERSION=3.12

# Diretório base para instalação
# Desenvolvimento: $HOME/Projetos
# Produção: /opt
BASE_DIR=/opt

# Diretório onde o código SUAP será clonado
SUAP_DIR=${BASE_DIR}/suap

# Diretório do virtualenv
# Desenvolvimento: ${SUAP_DIR}/.venv
# Produção: /opt/venv/suap
VENV_DIR=${BASE_DIR}/venv

# URL do repositório Git do SUAP
SUAP_GIT_URL=
EOF

  chmod 600 "${env_path}" 2>/dev/null || true
  msg_action "Arquivo .env criado em ${env_path} com valores padrão."
  msg_action "Edite o arquivo conforme seu ambiente antes de prosseguir."
}

# interactive_env_wizard(env_path)
# ensure_env_for_option(env_path, menu_option)
# Verifica e coleta apenas as variáveis necessárias para a opção escolhida.
# Se o .env já existe e contém as variáveis necessárias, não pergunta nada.
# Se falta alguma variável, pergunta somente as que faltam.
#
# Mapeamento de variáveis por opção:
#   1 (dev):         PYTHON_VERSION, BASE_DIR, SUAP_DIR, VENV_DIR, SUAP_GIT_URL
#   2 (prod):        PYTHON_VERSION, BASE_DIR, SUAP_DIR, VENV_DIR, SUAP_GIT_URL, GUNICORN_WORKERS, GUNICORN_THREADS, CELERY_MAX_WORKERS, CELERY_MIN_WORKERS, CELERY_BROKER_URL, CELERY_FLOWER_AUTH
#   3 (redis):       nenhuma
#   4 (nginx):       nenhuma
#   5 (docker dev):  PYTHON_VERSION, SUAP_GIT_URL, SUAP_DIR, SUAP_IMAGE
#   6 (docker prod): SUAP_DEPLOY_DIR, SUAP_DEPLOY_GIT_URL
#   7 (dockhand):    nenhuma
#   8 (update):      nenhuma (requer .env já existente do setup de produção)
#   9 (postgres):    POSTGRES_VERSION
#   10 (minio):      SUAP_MINIO_DIR, SUAP_MINIO_GIT_URL
#   11 (redis docker): nenhuma
#   14 (haproxy):      nenhuma
#   15 (arcane agent): nenhuma
#   12 (postgres docker): nenhuma
#   16 (doctor), 17 (configure), 18 (adopt): nenhuma
#   13 (arcane): nenhuma
ensure_env_for_option() {
  local env_path="${1}"
  local option="${2}"

  # Opções que não precisam de variáveis
  case "${option}" in
    3|4|7|8|9|11|12|13|14|15|16|17|18) return 0 ;;
  esac

  # Carregar variáveis existentes (se .env já existe)
  if [ -f "${env_path}" ]; then
    set -a
    source "${env_path}" 2>/dev/null || true
    set +a
  fi

  local needs_update=false
  local header_shown=false

  _show_header() {
    if [ "$header_shown" = "false" ]; then
      echo ""
      echo "${GREEN}=== Configuração do ambiente ===${NO_COLOR}"
      echo "Pressione Enter para aceitar o valor padrão entre colchetes."
      echo ""
      header_shown=true
    fi
  }

  # --- Variáveis comuns (opções 1, 2, 5, 6) ---

  # PYTHON_VERSION
  if [ -z "${PYTHON_VERSION:-}" ]; then
    _show_header
    echo "${GREEN}PYTHON_VERSION${NO_COLOR}"
    echo "  ${YELLOW}Descrição:${NO_COLOR} Versão do Python a ser utilizada."
    echo "  ${YELLOW}Exemplos:${NO_COLOR} 3.11, 3.12, 3.13"
    read -rp "  Valor [${GREEN}3.12${NO_COLOR}]: " _input
    PYTHON_VERSION="${_input:-3.12}"
    needs_update=true
    echo ""
  fi

  # Para Docker dev (5) precisa de PYTHON_VERSION, SUAP_GIT_URL e SUAP_DIR
  if [ "${option}" = "5" ]; then
    # SUAP_GIT_URL (necessária para clone do SUAP)
    if [ -z "${SUAP_GIT_URL:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_GIT_URL${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL do repositório Git do SUAP (${RED}obrigatório${NO_COLOR})."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} https://github.com/org/suap.git, git@github.com:org/suap.git"
      read -rp "  Valor (${RED}obrigatório${NO_COLOR}): " _input
      if [ -z "${_input}" ]; then
        msg_error "SUAP_GIT_URL é obrigatória. Não é possível continuar sem a URL do repositório."
        exit 1
      fi
      SUAP_GIT_URL="${_input}"
      needs_update=true
      echo ""
    fi
    # SUAP_DIR (caminho do código-fonte SUAP)
    if [ -z "${SUAP_DIR:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_DIR${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Caminho absoluto para o diretório do código SUAP."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} \$HOME/Projetos/suap, /opt/suap"
      local _suap_default="\$HOME/Projetos/suap"
      read -rp "  Valor [${GREEN}${_suap_default}${NO_COLOR}]: " _input
      SUAP_DIR="${_input:-$_suap_default}"
      needs_update=true
      echo ""
    fi
    # SUAP_IMAGE (registry de imagens)
    if [ -z "${SUAP_IMAGE:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_IMAGE${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL da imagem Docker principal do SUAP no registry."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} gitlab.instituicao.edu.br:4567/org/suap"
      local _image_default="gitlab.instituicao.edu.br:4567/org/suap"
      read -rp "  Valor [${GREEN}${_image_default}${NO_COLOR}]: " _input
      SUAP_IMAGE="${_input:-$_image_default}"
      needs_update=true
      echo ""
    fi
    # SUAP_PDF_IMAGE (imagem do serviço de PDF)
    if [ -z "${SUAP_PDF_IMAGE:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_PDF_IMAGE${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL da imagem Docker do serviço de geração de PDFs."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} gitlab.instituicao.edu.br:4567/org/suap-pdf:latest"
      local _pdf_default="gitlab.instituicao.edu.br:4567/org/suap-pdf:latest"
      read -rp "  Valor [${GREEN}${_pdf_default}${NO_COLOR}]: " _input
      SUAP_PDF_IMAGE="${_input:-$_pdf_default}"
      needs_update=true
      echo ""
    fi
    # SUAP_AI_IMAGE (imagem do serviço de IA)
    if [ -z "${SUAP_AI_IMAGE:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_AI_IMAGE${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL da imagem Docker do serviço de inteligência artificial."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} gitlab.instituicao.edu.br:4567/org/suap-ai:latest"
      local _ai_default="gitlab.instituicao.edu.br:4567/org/suap-ai:latest"
      read -rp "  Valor [${GREEN}${_ai_default}${NO_COLOR}]: " _input
      SUAP_AI_IMAGE="${_input:-$_ai_default}"
      needs_update=true
      echo ""
    fi
    if [ "$needs_update" = "true" ]; then
      _write_env "${env_path}"
    fi
    return 0
  fi

  # Para Docker prod (6) precisa de SUAP_DEPLOY_DIR e SUAP_DEPLOY_GIT_URL
  if [ "${option}" = "6" ]; then
    # SUAP_DEPLOY_DIR (caminho do suap_deploy)
    if [ -z "${SUAP_DEPLOY_DIR:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_DEPLOY_DIR${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Caminho absoluto para o repositório suap_deploy."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} \$HOME/Projetos/suap_deploy, /opt/suap_deploy"
      local _deploy_default="/opt/suap_deploy"
      read -rp "  Valor [${GREEN}${_deploy_default}${NO_COLOR}]: " _input
      SUAP_DEPLOY_DIR="${_input:-$_deploy_default}"
      needs_update=true
      echo ""
    fi
    # SUAP_DEPLOY_GIT_URL (URL do repositório suap_deploy)
    if [ -z "${SUAP_DEPLOY_GIT_URL:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_DEPLOY_GIT_URL${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL do repositório Git do suap_deploy (${RED}obrigatório${NO_COLOR})."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} git@gitlab.instituicao.edu.br:org/suap_deploy.git"
      read -rp "  Valor (${RED}obrigatório${NO_COLOR}): " _input
      if [ -z "${_input}" ]; then
        msg_error "SUAP_DEPLOY_GIT_URL é obrigatória. Não é possível continuar sem a URL do repositório."
        exit 1
      fi
      SUAP_DEPLOY_GIT_URL="${_input}"
      needs_update=true
      echo ""
    fi
    if [ "$needs_update" = "true" ]; then
      _write_env "${env_path}"
    fi
    return 0
  fi

  # Para MinIO (10) precisa de SUAP_MINIO_DIR e SUAP_MINIO_GIT_URL
  if [ "${option}" = "10" ]; then
    # SUAP_MINIO_DIR (caminho do suap-minio)
    if [ -z "${SUAP_MINIO_DIR:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_MINIO_DIR${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Caminho absoluto para o repositório suap-minio."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} /opt/suap-minio, \$HOME/Projetos/suap-minio"
      local _minio_default="/opt/suap-minio"
      read -rp "  Valor [${GREEN}${_minio_default}${NO_COLOR}]: " _input
      SUAP_MINIO_DIR="${_input:-$_minio_default}"
      needs_update=true
      echo ""
    fi
    # SUAP_MINIO_GIT_URL (URL do repositório suap-minio)
    if [ -z "${SUAP_MINIO_GIT_URL:-}" ]; then
      _show_header
      echo "${GREEN}SUAP_MINIO_GIT_URL${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL do repositório Git do suap-minio (${RED}obrigatório${NO_COLOR})."
      echo "  ${YELLOW}Exemplos:${NO_COLOR} git@gitlab.instituicao.edu.br:org/suap-minio.git"
      read -rp "  Valor (${RED}obrigatório${NO_COLOR}): " _input
      if [ -z "${_input}" ]; then
        msg_error "SUAP_MINIO_GIT_URL é obrigatória. Não é possível continuar sem a URL do repositório."
        exit 1
      fi
      SUAP_MINIO_GIT_URL="${_input}"
      needs_update=true
      echo ""
    fi
    if [ "$needs_update" = "true" ]; then
      _write_env "${env_path}"
    fi
    return 0
  fi

  # --- Variáveis de diretórios (opções 1, 2) ---

  if [ -z "${BASE_DIR:-}" ]; then
    _show_header
    local _default_base
    if [ "${option}" = "1" ]; then _default_base='$HOME/Projetos'; else _default_base="/opt"; fi
    echo "${GREEN}BASE_DIR${NO_COLOR}"
    echo "  ${YELLOW}Descrição:${NO_COLOR} Diretório base para instalação do projeto."
    echo "  ${YELLOW}Exemplos:${NO_COLOR} \$HOME/Projetos (dev), /opt (prod)"
    read -rp "  Valor [${GREEN}${_default_base}${NO_COLOR}]: " _input
    BASE_DIR="${_input:-$_default_base}"
    needs_update=true
    echo ""
  fi

  if [ -z "${SUAP_DIR:-}" ]; then
    _show_header
    echo "${GREEN}SUAP_DIR${NO_COLOR}"
    echo "  ${YELLOW}Descrição:${NO_COLOR} Diretório onde o código SUAP será clonado."
    echo "  ${YELLOW}Exemplos:${NO_COLOR} \${BASE_DIR}/suap, /opt/suap"
    local _suap_default='${BASE_DIR}/suap'
    read -rp "  Valor [${GREEN}\${BASE_DIR}/suap${NO_COLOR}]: " _input
    SUAP_DIR="${_input:-$_suap_default}"
    needs_update=true
    echo ""
  fi

  if [ -z "${VENV_DIR:-}" ]; then
    _show_header
    local _default_venv
    if [ "${option}" = "1" ]; then _default_venv='${SUAP_DIR}/.venv'; else _default_venv="/opt/venv"; fi
    echo "${GREEN}VENV_DIR${NO_COLOR}"
    echo "  ${YELLOW}Descrição:${NO_COLOR} Diretório do virtualenv Python."
    echo "  ${YELLOW}Exemplos:${NO_COLOR} \${SUAP_DIR}/.venv (dev), /opt/venv (prod)"
    read -rp "  Valor [${GREEN}${_default_venv}${NO_COLOR}]: " _input
    VENV_DIR="${_input:-$_default_venv}"
    needs_update=true
    echo ""
  fi

  # SUAP_GIT_URL (necessária para opções 1, 2)
  if [ -z "${SUAP_GIT_URL:-}" ]; then
    _show_header
    echo "${GREEN}SUAP_GIT_URL${NO_COLOR}"
    echo "  ${YELLOW}Descrição:${NO_COLOR} URL do repositório Git do SUAP (${RED}obrigatório${NO_COLOR})."
    echo "  ${YELLOW}Exemplos:${NO_COLOR} https://github.com/org/suap.git, git@github.com:org/suap.git"
    read -rp "  Valor (${RED}obrigatório${NO_COLOR}): " _input
    if [ -z "${_input}" ]; then
      msg_error "SUAP_GIT_URL é obrigatória. Não é possível continuar sem a URL do repositório."
      exit 1
    fi
    SUAP_GIT_URL="${_input}"
    needs_update=true
    echo ""
  fi

  # --- Variáveis de produção (opção 2) ---

  if [ "${option}" = "2" ]; then
    if [ -z "${GUNICORN_WORKERS:-}" ]; then
      _show_header
      echo "${GREEN}GUNICORN_WORKERS${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Número de workers do Gunicorn (recomendado: 2n+1, n = nº CPUs)."
      read -rp "  Valor [${GREEN}5${NO_COLOR}]: " _input
      GUNICORN_WORKERS="${_input:-5}"
      needs_update=true
      echo ""
    fi

    if [ -z "${GUNICORN_THREADS:-}" ]; then
      _show_header
      echo "${GREEN}GUNICORN_THREADS${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Número de threads por worker do Gunicorn."
      read -rp "  Valor [${GREEN}1${NO_COLOR}]: " _input
      GUNICORN_THREADS="${_input:-1}"
      needs_update=true
      echo ""
    fi

    if [ -z "${CELERY_MAX_WORKERS:-}" ]; then
      _show_header
      echo "${GREEN}CELERY_MAX_WORKERS${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Máximo de workers do Celery (autoscale)."
      read -rp "  Valor [${GREEN}5${NO_COLOR}]: " _input
      CELERY_MAX_WORKERS="${_input:-5}"
      needs_update=true
      echo ""
    fi

    if [ -z "${CELERY_MIN_WORKERS:-}" ]; then
      _show_header
      echo "${GREEN}CELERY_MIN_WORKERS${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Mínimo de workers do Celery (autoscale)."
      read -rp "  Valor [${GREEN}2${NO_COLOR}]: " _input
      CELERY_MIN_WORKERS="${_input:-2}"
      needs_update=true
      echo ""
    fi

    if [ -z "${CELERY_BROKER_URL:-}" ]; then
      _show_header
      echo "${GREEN}CELERY_BROKER_URL${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} URL do broker Redis usado pelo Celery."
      echo "  ${YELLOW}Formato:${NO_COLOR} redis://HOST:PORTA/DB"
      read -rp "  Valor [${GREEN}redis://127.0.0.1:6379/3${NO_COLOR}]: " _input
      CELERY_BROKER_URL="${_input:-redis://127.0.0.1:6379/3}"
      needs_update=true
      echo ""
    fi

    if [ -z "${CELERY_FLOWER_AUTH:-}" ]; then
      _show_header
      echo "${GREEN}CELERY_FLOWER_AUTH${NO_COLOR}"
      echo "  ${YELLOW}Descrição:${NO_COLOR} Autenticação do Celery Flower (interface web)."
      echo "  ${YELLOW}Formato:${NO_COLOR} usuario:senha"
      read -rp "  Valor [${GREEN}admin:admin${NO_COLOR}]: " _input
      CELERY_FLOWER_AUTH="${_input:-admin:admin}"
      needs_update=true
      echo ""
    fi
  fi

  # --- Gravar .env se houve atualização ---
  if [ "$needs_update" = "true" ]; then
    _write_env "${env_path}"
  fi
}

# _write_env(env_path)
# Grava o arquivo .env com todas as variáveis coletadas
_write_env() {
  local env_path="${1}"

  # Usar heredoc SEM expansão ('ENVEOF') e substituir via printf
  # para preservar strings como ${BASE_DIR}/suap literalmente
  {
    echo "# ============================================================="
    echo "# Configuração centralizada do suap-setup"
    echo "# Edite este arquivo conforme seu ambiente"
    echo "# ============================================================="
    echo ""
    echo "# Versão do Python a ser utilizada"
    printf 'PYTHON_VERSION=%s\n' "${PYTHON_VERSION:-3.12}"
    echo ""
    echo "# Diretório base para instalação"
    printf 'BASE_DIR=%s\n' "${BASE_DIR:-/opt}"
    echo ""
    echo "# Diretório onde o código SUAP será clonado"
    local _suap_default='${BASE_DIR}/suap'
    printf 'SUAP_DIR=%s\n' "${SUAP_DIR:-$_suap_default}"
    echo ""
    echo "# Diretório do virtualenv"
    local _venv_default='${SUAP_DIR}/.venv'
    printf 'VENV_DIR=%s\n' "${VENV_DIR:-$_venv_default}"
    echo ""
    echo "# URL do repositório Git do SUAP"
    printf 'SUAP_GIT_URL=%s\n' "${SUAP_GIT_URL:-}"
    echo ""
    echo "# --- Gunicorn (produção) ---"
    echo "# Número de workers (recomendado: 2n + 1, onde n = nº de CPUs)"
    printf 'GUNICORN_WORKERS=%s\n' "${GUNICORN_WORKERS:-5}"
    echo ""
    echo "# Número de threads por worker"
    printf 'GUNICORN_THREADS=%s\n' "${GUNICORN_THREADS:-1}"
    echo ""
    echo "# --- Celery (produção) ---"
    echo "# URL do broker Redis"
    printf 'CELERY_BROKER_URL=%s\n' "${CELERY_BROKER_URL:-redis://127.0.0.1:6379/3}"
    echo ""
    echo "# Autenticação do Celery Flower (usuario:senha)"
    printf 'CELERY_FLOWER_AUTH=%s\n' "${CELERY_FLOWER_AUTH:-admin:admin}"
    echo ""
    echo "# Máximo de workers (autoscale)"
    printf 'CELERY_MAX_WORKERS=%s\n' "${CELERY_MAX_WORKERS:-5}"
    echo ""
    echo "# Mínimo de workers (autoscale)"
    printf 'CELERY_MIN_WORKERS=%s\n' "${CELERY_MIN_WORKERS:-2}"
    echo ""
    echo "# Filas do Celery (separadas por vírgula)"
    printf 'CELERY_QUEUE=%s\n' "${CELERY_QUEUE:-geral,beat}"
    echo ""
    echo "# --- Docker ---"
    # Imagens Docker: só gravar se definidas (usadas apenas pelo docker dev, opção 5)
    if [ -n "${SUAP_IMAGE:-}" ]; then
      echo "# Imagem Docker do SUAP no registry"
      printf 'SUAP_IMAGE=%s\n' "${SUAP_IMAGE}"
      echo ""
    fi
    if [ -n "${SUAP_PDF_IMAGE:-}" ]; then
      echo "# Imagem Docker do serviço de PDF"
      printf 'SUAP_PDF_IMAGE=%s\n' "${SUAP_PDF_IMAGE}"
      echo ""
    fi
    if [ -n "${SUAP_AI_IMAGE:-}" ]; then
      echo "# Imagem Docker do serviço de IA"
      printf 'SUAP_AI_IMAGE=%s\n' "${SUAP_AI_IMAGE}"
      echo ""
    fi
    echo "# Diretório do repositório suap_deploy (produção Docker)"
    printf 'SUAP_DEPLOY_DIR=%s\n' "${SUAP_DEPLOY_DIR:-/opt/suap_deploy}"
    echo ""
    echo "# URL do repositório Git do suap_deploy"
    printf 'SUAP_DEPLOY_GIT_URL=%s\n' "${SUAP_DEPLOY_GIT_URL:-git@gitlab.instituicao.edu.br:org/suap_deploy.git}"
    echo ""
    echo "# --- PostgreSQL ---"
    echo "# Versão do PostgreSQL a ser instalada"
    printf 'POSTGRES_VERSION=%s\n' "${POSTGRES_VERSION:-16}"
    # MinIO: só gravar se definidas (usadas apenas pela opção 10)
    if [ -n "${SUAP_MINIO_DIR:-}" ] || [ -n "${SUAP_MINIO_GIT_URL:-}" ]; then
      echo ""
      echo "# --- MinIO ---"
      echo "# Diretório do repositório suap-minio"
      printf 'SUAP_MINIO_DIR=%s\n' "${SUAP_MINIO_DIR:-/opt/suap-minio}"
      echo ""
      echo "# URL do repositório Git do suap-minio"
      printf 'SUAP_MINIO_GIT_URL=%s\n' "${SUAP_MINIO_GIT_URL:-}"
    fi
    # Gerenciamento de VMs: só gravar se definidas (suap-setup configure)
    local _vm_k _vm_header_done=""
    for _vm_k in SUAP_NODE_MODE SUAP_NODE_ROLE SUAP_PYTHON_PKG SUAP_GIT_BRANCH SUAP_GIT_SSH_KEY SUAP_PIP_GROUP SUAP_REQUIREMENTS_FILE \
      CELERY_MAX_MEMORY_PER_CHILD CELERY_MAX_TASKS_PER_CHILD CELERY_EXTRA_ARGS \
      SUAP_UPDATE_MIGRATE SUAP_UPDATE_COLLECTSTATIC SUAP_UPDATE_SYNC_PERMISSIONS \
      SUAP_UPDATE_POST_COLLECTSTATIC_HOOK SUAP_UPDATE_POST_CODE_HOOK SUAP_UPDATE_RESTART_FLOWER; do
      if [ -n "${!_vm_k:-}" ]; then
        if [ -z "${_vm_header_done}" ]; then
          echo ""
          echo "# --- Gerenciamento de VMs (suap-setup configure) ---"
          _vm_header_done=1
        fi
        printf '%s=%s\n' "${_vm_k}" "${!_vm_k}"
      fi
    done
  } > "${env_path}"

  echo ""
  echo "${GREEN}=== Arquivo .env criado com sucesso ===${NO_COLOR}"
  echo "  Caminho: ${GREEN}${env_path}${NO_COLOR}"
  echo ""
  # Exibir variáveis gravadas (lidas do arquivo para evitar problemas de interpolação)
  while IFS='=' read -r _k _v; do
    [[ -z "$_k" || "$_k" =~ ^[[:space:]]*# ]] && continue
    _k=$(echo "$_k" | xargs)
    printf '  %-18s = %s\n' "$_k" "$_v"
  done < <(grep -v '^\s*#' "${env_path}" | grep -v '^\s*$')
  echo ""
  msg_action "Configuração salva. Prosseguindo..."
}

# interactive_env_wizard(env_path)
# Mantida para compatibilidade — chama ensure_env_for_option com opção 1 (dev defaults)
interactive_env_wizard() {
  ensure_env_for_option "${1}" "1"
}

# load_env_file(env_path)
# Carrega variáveis do arquivo .env centralizado.
# Cria o arquivo com valores padrão se não existir.
# Parâmetros: caminho absoluto do .env
# Expande o valor de uma linha do .env SEM eval (não executa nada do conteúdo):
# remove aspas externas (aspas simples = literal), expande ${NOME} de variáveis já definidas, $HOME e ~/ inicial.
env_expand_value() {
  local v="$1" name val pre post n=0
  case "$v" in
    \'*\') v="${v#\'}"; printf '%s' "${v%\'}"; return 0 ;;
    \"*\") v="${v#\"}"; v="${v%\"}" ;;
  esac
  case "$v" in "~/"*) v="${HOME}/${v#\~/}" ;; esac
  v="${v//\$HOME/${HOME}}"
  while [[ "$v" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\} ]] && [ "$n" -lt 20 ]; do
    name="${BASH_REMATCH[1]}"
    val="${!name:-}"
    pre="${v%%"\${${name}}"*}"
    post="${v#*"\${${name}}"}"
    v="${pre}${val}${post}"
    n=$((n + 1))
  done
  printf '%s' "$v"
}
load_env_file() {
  local env_path="${1}"

  if [ ! -f "${env_path}" ]; then
    create_default_env "${env_path}"
  fi
  # Sem leitura, seguir com os padrões levaria a caminhos errados (ex.: SUAP_DEPLOY_DIR).
  if [ ! -r "${env_path}" ]; then
    msg_error "Sem permissão de leitura em ${env_path} (dono: $(stat -c '%U' "${env_path}" 2>/dev/null || echo '?'))."
    msg_error "Corrija com: sudo chown -R \"$(id -un)\" \"$(dirname "${env_path}")\""
    exit 1
  fi

  # Carregar variáveis ignorando comentários e linhas vazias
  while IFS='=' read -r key value; do
    # Ignorar linhas vazias e comentários
    [[ -z "${key}" || "${key}" =~ ^[[:space:]]*# ]] && continue
    # Remover espaços em branco ao redor da chave
    key=$(echo "${key}" | xargs)
    # Expandir variáveis no valor (ex: ${BASE_DIR}/suap)
    value="$(env_expand_value "${value}")"
    export "${key}=${value}"
  done < <(grep -v '^\s*#' "${env_path}" | grep -v '^\s*$')
}

# resolve_git_url(env_path)
# Lê SUAP_GIT_URL do .env ou solicita ao usuário via prompt interativo.
# Persiste o valor informado no .env para uso futuro.
# Parâmetros: caminho do .env
# Exit 1 se URL informada estiver vazia
resolve_git_url() {
  local env_path="${1}"

  if [ -n "${SUAP_GIT_URL:-}" ]; then
    msg_skip "SUAP_GIT_URL já configurada: ${SUAP_GIT_URL}"
    return 0
  fi

  echo ""
  read -rp "Informe a URL do repositório Git do SUAP: " SUAP_GIT_URL

  if [ -z "${SUAP_GIT_URL}" ]; then
    msg_error "URL do repositório não pode ser vazia."
    exit 1
  fi

  # Persistir no .env
  sed -i "s|^SUAP_GIT_URL=.*|SUAP_GIT_URL=${SUAP_GIT_URL}|" "${env_path}"
  export SUAP_GIT_URL
  msg_action "SUAP_GIT_URL salva no arquivo .env."
}

# --- Detecção de Distribuição ---

# detect_distro()
# Primeiro verifica uname -s: se "Darwin" → classifica como "macos".
# Caso contrário, lê /etc/os-release e classifica em "deb", "rpm" ou "arch".
# Retorno: define DISTRO_TYPE ("deb"|"rpm"|"arch"|"macos") e DISTRO_NAME
# Exit 3 se:
#   - não é macOS E /etc/os-release não existe
#   - distro não suportada (não é Debian, RPM nem Arch)
detect_distro() {
  # Verificar macOS antes de ler /etc/os-release
  if [ "$(uname -s)" = "Darwin" ]; then
    DISTRO_TYPE="macos"
    DISTRO_NAME="macos"
    export DISTRO_TYPE
    export DISTRO_NAME
    return 0
  fi

  if [ ! -f /etc/os-release ]; then
    msg_error "Arquivo /etc/os-release não encontrado. Não é possível detectar a distribuição."
    exit 3
  fi

  local id=""
  local id_like=""

  # Ler ID e ID_LIKE do /etc/os-release
  id=$(grep -oP '^ID=\K.*' /etc/os-release | tr -d '"')
  id_like=$(grep -oP '^ID_LIKE=\K.*' /etc/os-release | tr -d '"')

  # Classificar por família
  if echo "${id} ${id_like}" | grep -qiE '(debian|ubuntu)'; then
    DISTRO_TYPE="deb"
    DISTRO_NAME="${id}"
  elif echo "${id} ${id_like}" | grep -qiE '(rhel|fedora|centos|alma|rocky)'; then
    DISTRO_TYPE="rpm"
    DISTRO_NAME="${id}"
  elif echo "${id} ${id_like}" | grep -qiE '(arch)'; then
    DISTRO_TYPE="arch"
    DISTRO_NAME="${id}"
  else
    msg_error "Distribuição não suportada: ${id}. Somente distribuições Debian-like, RPM-like, Arch-like e macOS são suportadas."
    exit 3
  fi

  export DISTRO_TYPE
  export DISTRO_NAME
}

# get_supervisor_conf_dir()
# Retorna o diretório de configuração do Supervisor baseado na distro.
# Debian: "/etc/supervisor/conf.d"
# RPM:    "/etc/supervisord.d"
# Arch:   "/etc/supervisor.d/"
# macOS:  N/A (não suporta produção)
get_supervisor_conf_dir() {
  case "${DISTRO_TYPE}" in
    deb)  echo "/etc/supervisor/conf.d" ;;
    rpm)  echo "/etc/supervisord.d" ;;
    arch) echo "/etc/supervisor.d/" ;;
  esac
}

# get_nginx_conf_path()
# Retorna o caminho de destino da configuração do Nginx.
# Debian: "/etc/nginx/sites-available/suap"
# RPM:    "/etc/nginx/conf.d/suap.conf"
# Arch:   "/etc/nginx/conf.d/suap.conf"
# macOS:  N/A
get_nginx_conf_path() {
  case "${DISTRO_TYPE}" in
    deb)  echo "/etc/nginx/sites-available/suap" ;;
    rpm)  echo "/etc/nginx/conf.d/suap.conf" ;;
    arch) echo "/etc/nginx/conf.d/suap.conf" ;;
    *)    echo "/etc/nginx/conf.d/suap.conf" ;;
  esac
}

# --- Verificações Idempotentes ---

# is_pkg_installed(pkg_name)
# Verifica se um pacote está instalado.
# Usa dpkg (Debian), rpm -q (RPM), pacman (Arch) ou brew (macOS) conforme DISTRO_TYPE.
# Retorno: 0 se instalado, 1 caso contrário
is_pkg_installed() {
  local pkg_name="${1}"

  case "${DISTRO_TYPE}" in
    deb)
      dpkg -l | grep -q "^ii  ${pkg_name} " 2>/dev/null
      ;;
    rpm)
      rpm -q "${pkg_name}" &>/dev/null
      ;;
    arch)
      pacman -Q "${pkg_name}" &>/dev/null
      ;;
    macos)
      brew list --formula 2>/dev/null | grep -q "^${pkg_name}$"
      ;;
    *)
      return 1
      ;;
  esac
}

# check_all_packages_installed(pkg_list...)
# Verifica se todos os pacotes da lista estão instalados.
# Retorno: 0 se todos instalados, 1 se algum faltando
check_all_packages_installed() {
  local pkg
  for pkg in "$@"; do
    if ! is_pkg_installed "${pkg}"; then
      return 1
    fi
  done
  return 0
}

# --- Verificação de Pré-requisitos Docker ---

# check_docker_available()
# Verifica se Docker e Docker Compose estão instalados.
# Comportamento por DISTRO_TYPE quando Docker não está presente:
#   deb/rpm: oferece instalar via docker/install-docker.sh (se existir). Se o
#            script não existir ou o usuário recusar, exibe URL e faz exit 1.
#   arch:    oferece instalar via pacman -S --needed --noconfirm docker docker-compose.
#            Se o usuário recusar, faz exit 1.
#   macos:   exibe mensagem advisory com URL do Docker Desktop e faz exit 1.
# Após Docker presente, verifica Docker Compose (docker compose version).
# Requer: DISTRO_TYPE definida (via detect_distro)
# Exit 1 se Docker ou Docker Compose não estiverem disponíveis
check_docker_available() {
  local install_script
  install_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docker/install-docker.sh"

  if ! command -v docker &>/dev/null; then
    case "${DISTRO_TYPE}" in
      deb|rpm)
        if [ -x "${install_script}" ]; then
          msg_action "Docker não está instalado."
          read -rp "Deseja instalar o Docker agora? [s/N]: " _resposta
          if [[ "${_resposta}" =~ ^[sS]$ ]]; then
            sudo bash "${install_script}"
            if ! command -v docker &>/dev/null; then
              msg_error "Falha ao instalar Docker. Verifique os erros acima."
              exit 1
            fi
          else
            msg_error "Docker é necessário para prosseguir."
            msg_error "Instruções: https://docs.docker.com/engine/install/"
            exit 1
          fi
        else
          msg_error "Docker não está instalado."
          msg_error "Instruções: https://docs.docker.com/engine/install/"
          exit 1
        fi
        ;;
      arch)
        msg_action "Docker não está instalado."
        read -rp "Deseja instalar Docker e Docker Compose via pacman? [s/N]: " _resposta
        if [[ "${_resposta}" =~ ^[sS]$ ]]; then
          sudo pacman -S --needed --noconfirm docker docker-compose
          if ! command -v docker &>/dev/null; then
            msg_error "Falha ao instalar Docker. Verifique os erros acima."
            exit 1
          fi
        else
          msg_error "Docker é necessário para prosseguir."
          exit 1
        fi
        ;;
      macos)
        msg_error "Docker não está instalado."
        msg_error "No macOS, o Docker Desktop é obrigatório."
        msg_error "Download: https://docs.docker.com/desktop/install/mac-install/"
        exit 1
        ;;
      *)
        msg_error "Docker não está instalado. Instale o Docker antes de prosseguir."
        msg_error "Instruções: https://docs.docker.com/engine/install/"
        exit 1
        ;;
    esac
  fi

  # Verificar se o usuário atual tem acesso ao socket Docker
  # Após instalação recente, o grupo 'docker' pode não estar ativo na sessão
  if ! docker info &>/dev/null 2>&1; then
    if id -nG | grep -qw docker || getent group docker | grep -qw "${USER}"; then
      # Usuário está no grupo docker mas o grupo não está ativo na sessão
      msg_action "O grupo 'docker' não está ativo nesta sessão."
      msg_action "Aplicando permissões no socket Docker..."
      sudo chmod 666 /var/run/docker.sock
      if ! docker info &>/dev/null 2>&1; then
        msg_error "Não foi possível acessar o Docker."
        msg_error "Faça logout e login novamente, ou execute: newgrp docker"
        exit 1
      fi
    else
      # Usuário não está no grupo docker — adicionar
      msg_action "Adicionando usuário '${USER}' ao grupo docker..."
      sudo usermod -aG docker "${USER}"
      sudo chmod 666 /var/run/docker.sock
      if ! docker info &>/dev/null 2>&1; then
        msg_error "Não foi possível acessar o Docker."
        msg_error "Faça logout e login novamente, ou execute: newgrp docker"
        exit 1
      fi
    fi
  fi

  if ! docker compose version &>/dev/null; then
    msg_error "Docker Compose não está disponível. Instale o plugin Docker Compose."
    msg_error "Instruções: https://docs.docker.com/compose/install/"
    exit 1
  fi
}

# --- Gerenciamento de Usuário www-data ---

# ensure_www_data_uid_gid()
# Garante que o usuário www-data possui UID 33 e GID 33 (compatibilidade com suap_deploy).
# Requer: DISTRO_TYPE, SUAP_DIR, VENV_DIR, BASE_DIR definidos
# Retorno: 0 se sucesso
# Exit 1 se conflito de UID/GID com outro usuário/grupo
ensure_www_data_uid_gid() {
  # 1. macOS: pular verificação
  if [ "${DISTRO_TYPE}" = "macos" ]; then
    msg_skip "UID/GID 33 não se aplica ao macOS"
    return 0
  fi

  # 2. Verificar se já existe outro usuário com UID 33 (que não seja www-data)
  local uid_owner
  uid_owner=$(getent passwd 33 2>/dev/null | cut -d: -f1 || true)
  if [ -n "${uid_owner}" ] && [ "${uid_owner}" != "www-data" ]; then
    msg_error "UID 33 já está em uso pelo usuário '${uid_owner}'. Conflito impede criação/correção do www-data."
    exit 1
  fi

  # 3. Verificar se já existe outro grupo com GID 33 (que não seja www-data)
  local gid_owner
  gid_owner=$(getent group 33 2>/dev/null | cut -d: -f1 || true)
  if [ -n "${gid_owner}" ] && [ "${gid_owner}" != "www-data" ]; then
    msg_error "GID 33 já está em uso pelo grupo '${gid_owner}'. Conflito impede criação/correção do www-data."
    exit 1
  fi

  # 4. Se www-data não existe: criar grupo e usuário
  if ! getent passwd www-data &>/dev/null; then
    groupadd -g 33 www-data
    useradd -u 33 -g www-data -s /usr/sbin/nologin -d /nonexistent www-data
    msg_action "Usuário www-data criado com UID/GID 33"
    return 0
  fi

  # www-data existe — verificar UID e GID atuais
  local current_uid current_gid
  current_uid=$(id -u www-data)
  current_gid=$(id -g www-data)

  # 5. Se UID != 33 ou GID != 33: corrigir
  if [ "${current_uid}" -ne 33 ] || [ "${current_gid}" -ne 33 ]; then
    local OLD_UID="${current_uid}"
    local OLD_GID="${current_gid}"

    if [ "${current_gid}" -ne 33 ]; then
      groupmod -g 33 www-data
    fi
    if [ "${current_uid}" -ne 33 ]; then
      usermod -u 33 www-data
    fi

    # Atualizar propriedade de arquivos nos diretórios do projeto
    find "${SUAP_DIR}" "${VENV_DIR}" "${BASE_DIR}/logs" -user "${OLD_UID}" -exec chown www-data {} \;
    find "${SUAP_DIR}" "${VENV_DIR}" "${BASE_DIR}/logs" -group "${OLD_GID}" -exec chgrp www-data {} \;

    msg_action "UID/GID do www-data corrigido para 33"
    return 0
  fi

  # 6. www-data já possui UID 33 e GID 33
  msg_skip "www-data já possui UID/GID 33"
  return 0
}

# --- Instalação do wkhtmltopdf (binário estático) ---

# install_wkhtmltopdf()
# Instala o wkhtmltopdf a partir do binário estático "linux-generic" publicado
# nos releases do projeto no GitHub. O pacote foi removido do Debian trixie e o
# projeto upstream está arquivado; o build genérico não depende dos pacotes da
# distro e é a mesma abordagem usada pela imagem oficial do suap-pdf.
#
# Idempotente: se wkhtmltopdf já estiver no PATH, não faz nada.
# Instala os binários em /usr/local/bin (local correto para binários manuais,
# fora do controle do gerenciador de pacotes).
#
# Requer: curl ou wget, tar (com suporte a xz) e sudo.
# Suporta: amd64 e i386 (únicas arquiteturas Linux publicadas no release).
install_wkhtmltopdf() {
  local version="0.12.4"

  if command -v wkhtmltopdf &>/dev/null; then
    msg_skip "wkhtmltopdf já está instalado ($(command -v wkhtmltopdf))"
    return 0
  fi

  # Determinar a arquitetura do pacote a partir da arquitetura do sistema
  local sys_arch pkg_arch
  sys_arch="$(uname -m)"
  case "${sys_arch}" in
    x86_64|amd64) pkg_arch="amd64" ;;
    i386|i686)    pkg_arch="i386" ;;
    *)
      msg_error "wkhtmltopdf: arquitetura '${sys_arch}' não possui binário estático publicado (apenas amd64/i386)."
      return 1
      ;;
  esac

  local tarball="wkhtmltox-${version}_linux-generic-${pkg_arch}.tar.xz"
  local url="https://github.com/wkhtmltopdf/wkhtmltopdf/releases/download/${version}/${tarball}"

  msg_action "Instalando wkhtmltopdf ${version} (binário estático ${pkg_arch})"

  local tmp_dir
  tmp_dir="$(mktemp -d)"

  # Baixar o tarball (curl ou wget, o que estiver disponível)
  if command -v curl &>/dev/null; then
    if ! curl -fL --retry 3 -o "${tmp_dir}/wkhtmltox.tar.xz" "${url}"; then
      msg_error "Falha ao baixar wkhtmltopdf de ${url}"
      rm -rf "${tmp_dir}"
      return 1
    fi
  elif command -v wget &>/dev/null; then
    if ! wget -O "${tmp_dir}/wkhtmltox.tar.xz" "${url}"; then
      msg_error "Falha ao baixar wkhtmltopdf de ${url}"
      rm -rf "${tmp_dir}"
      return 1
    fi
  else
    msg_error "wkhtmltopdf: nem curl nem wget estão disponíveis para o download."
    rm -rf "${tmp_dir}"
    return 1
  fi

  # Extrair e instalar os binários em /usr/local/bin
  if ! tar -xf "${tmp_dir}/wkhtmltox.tar.xz" -C "${tmp_dir}"; then
    msg_error "Falha ao extrair ${tarball}."
    rm -rf "${tmp_dir}"
    return 1
  fi

  if [ ! -d "${tmp_dir}/wkhtmltox/bin" ]; then
    msg_error "wkhtmltopdf: estrutura inesperada no tarball (bin/ não encontrado)."
    rm -rf "${tmp_dir}"
    return 1
  fi

  sudo install -m 0755 "${tmp_dir}/wkhtmltox/bin/wkhtmltopdf" /usr/local/bin/wkhtmltopdf
  sudo install -m 0755 "${tmp_dir}/wkhtmltox/bin/wkhtmltoimage" /usr/local/bin/wkhtmltoimage

  rm -rf "${tmp_dir}"

  # Atualizar o cache de fontes (necessário para renderização correta)
  if command -v fc-cache &>/dev/null; then
    fc-cache -f &>/dev/null || true
  fi

  if command -v wkhtmltopdf &>/dev/null; then
    msg_action "wkhtmltopdf instalado em /usr/local/bin"
    return 0
  else
    msg_error "wkhtmltopdf: instalação concluída mas o binário não está acessível no PATH."
    return 1
  fi
}

# --- Configuração de Locale e Timezone (interativa) ---

# ensure_locale_timezone()
# Verifica o locale e o timezone atuais do sistema e, caso difiram do padrão do
# SUAP, pergunta ao usuário se deseja ajustá-los para o padrão. Se já estiverem
# no padrão, apenas pula (sem perguntar).
#
# Padrões (configuráveis via .env, com fallback):
#   SUAP_LOCALE   (padrão: pt_BR.UTF-8)
#   SUAP_TIMEZONE (padrão: America/Fortaleza)
#
# A resposta padrão (Enter) é SIM (aplicar o padrão), pois o SUAP depende do
# locale pt_BR para formatação correta de datas/moeda. O usuário pode recusar.
#
# Comportamento por DISTRO_TYPE:
#   deb:   locale-gen + update-locale; timezone via timedatectl
#   rpm:   glibc-langpack-pt + localectl; timezone via timedatectl
#   arch:  habilita no /etc/locale.gen + locale-gen + localectl; timezone timedatectl
#   macos: locale não se aplica; timezone via systemsetup
#
# Requer: DISTRO_TYPE definida (via detect_distro ou export no script).
ensure_locale_timezone() {
  local target_locale="${SUAP_LOCALE:-pt_BR.UTF-8}"
  local target_tz="${SUAP_TIMEZONE:-America/Fortaleza}"

  _confirm_default_yes() {
    # $1 = pergunta; retorna 0 (sim) por padrão quando o usuário aperta Enter
    local _resp
    read -rp "$1 [S/n]: " _resp
    _resp="${_resp:-S}"
    [[ "${_resp}" =~ ^[sS]$ ]]
  }

  # ---------- LOCALE ----------
  if [ "${DISTRO_TYPE}" = "macos" ]; then
    msg_skip "Locale não se aplica ao macOS"
  else
    local current_locale
    current_locale=$(locale 2>/dev/null | grep "^LANG=" | cut -d= -f2 | tr -d '"' || echo "")
    if [ "${current_locale}" = "${target_locale}" ]; then
      msg_skip "Locale já está no padrão (${target_locale})"
    else
      echo ""
      echo "Locale atual: ${YELLOW}${current_locale:-<não definido>}${NO_COLOR} (padrão do SUAP: ${GREEN}${target_locale}${NO_COLOR})"
      if _confirm_default_yes "Deseja ajustar o locale para ${target_locale}?"; then
        msg_action "Configurando locale para ${target_locale}"
        case "${DISTRO_TYPE}" in
          deb)
            sudo locale-gen "${target_locale}"
            sudo update-locale LANG="${target_locale}"
            ;;
          rpm)
            sudo dnf install -y glibc-langpack-pt
            sudo localectl set-locale LANG="${target_locale}"
            ;;
          arch)
            # Descomenta a linha correspondente no /etc/locale.gen antes de gerar
            sudo sed -i "s/^#\s*${target_locale} UTF-8/${target_locale} UTF-8/" /etc/locale.gen
            sudo locale-gen
            sudo localectl set-locale LANG="${target_locale}"
            ;;
        esac
      else
        msg_skip "Locale mantido como está (${current_locale:-<não definido>})"
      fi
    fi
  fi

  # ---------- TIMEZONE ----------
  local current_tz
  if [ "${DISTRO_TYPE}" = "macos" ]; then
    current_tz=$(systemsetup -gettimezone 2>/dev/null | awk -F': ' '{print $2}' || echo "")
  else
    current_tz=$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo "")
  fi

  if [ "${current_tz}" = "${target_tz}" ]; then
    msg_skip "Timezone já está no padrão (${target_tz})"
  else
    echo ""
    echo "Timezone atual: ${YELLOW}${current_tz:-<não definido>}${NO_COLOR} (padrão do SUAP: ${GREEN}${target_tz}${NO_COLOR})"
    if _confirm_default_yes "Deseja ajustar o timezone para ${target_tz}?"; then
      msg_action "Configurando timezone para ${target_tz}"
      if [ "${DISTRO_TYPE}" = "macos" ]; then
        sudo systemsetup -settimezone "${target_tz}"
      else
        sudo timedatectl set-timezone "${target_tz}"
      fi
    else
      msg_skip "Timezone mantido como está (${current_tz:-<não definido>})"
    fi
  fi
}

# =============================================================
# Manifesto de Estado (para a funcionalidade de reversão)
# =============================================================
# Cada rotina de instalação registra, em um manifesto por funcionalidade, os
# artefatos que efetivamente criou (diretórios, arquivos, pacotes instalados por
# ela, binários, serviços, usuários, etc.). A reversão lê esse manifesto e desfaz
# apenas o que consta nele — nunca o que já existia no sistema.
#
# Formato de cada linha (delimitado por TAB):
#   <tipo>\t<identificador>\t<metadado-opcional>
#
# Tipos: dir, file, symlink, package, binary, service, user, pg_db, pg_user,
#        file_lines, repo_added

# _manifest_state_dir()
# Resolve o diretório onde os manifestos são gravados (ver lib/paths.sh):
#   1. SUAP_SETUP_STATE_DIR, diretório de estado novo com dados, ou <repo>/.state legado
#   2. Instalação por tarball: diretório de estado novo; clone: <repo>/.state
#   3. Fallback de sistema (/var/lib/suap-setup) se o escolhido não for gravável
# Ecoa o caminho do diretório (criando-o) e retorna 0; retorna 1 em falha.
_manifest_state_dir() {
  local state_dir sys_state
  state_dir="$(suap_setup_resolve_state_dir)"
  if mkdir -p "${state_dir}" 2>/dev/null && [ -w "${state_dir}" ]; then
    echo "${state_dir}"
    return 0
  fi
  # Fallback de sistema
  sys_state="$(suap_setup_default_state_dir)"
  if mkdir -p "${sys_state}" 2>/dev/null && [ -w "${sys_state}" ]; then
    echo "${sys_state}"
    return 0
  fi
  return 1
}

# manifest_path(chave)
# Ecoa o caminho completo do arquivo de manifesto para a chave informada,
# garantindo que o diretório de estado exista.
# Ex.: manifest_path "suap-dev" -> <repo>/.state/suap-dev.manifest
manifest_path() {
  local key="${1}"
  local dir
  if ! dir="$(_manifest_state_dir)"; then
    msg_error "Não foi possível criar o diretório de estado do manifesto."
    return 1
  fi
  echo "${dir}/${key}.manifest"
}

# manifest_has(chave, tipo, id)
# Retorna 0 se a entrada (tipo + id) já existe no manifesto da chave.
manifest_has() {
  local key="${1}" type="${2}" id="${3}"
  local file
  file="$(manifest_path "${key}")" || return 1
  [ -f "${file}" ] || return 1
  # Compara tipo e id exatos (campos 1 e 2 separados por TAB)
  grep -qP "^${type}\t${id}(\t|\$)" "${file}" 2>/dev/null
}

# manifest_record(chave, tipo, id, [meta])
# Adiciona a entrada ao manifesto, se ainda não existir (idempotente).
manifest_record() {
  local key="${1}" type="${2}" id="${3}" meta="${4:-}"
  local file
  file="$(manifest_path "${key}")" || return 1

  if manifest_has "${key}" "${type}" "${id}"; then
    return 0
  fi

  printf '%s\t%s\t%s\n' "${type}" "${id}" "${meta}" >> "${file}"
}

# manifest_entries(chave)
# Emite as entradas do manifesto (uma por linha), para iteração na reversão.
# Não emite nada se o manifesto não existir.
manifest_entries() {
  local key="${1}"
  local file
  file="$(manifest_path "${key}")" || return 1
  [ -f "${file}" ] || return 0
  # Ignora linhas vazias
  grep -v '^[[:space:]]*$' "${file}" 2>/dev/null || true
}

# manifest_remove_entry(chave, tipo, id)
# Remove a linha correspondente (tipo + id) do manifesto após reverter.
manifest_remove_entry() {
  local key="${1}" type="${2}" id="${3}"
  local file
  file="$(manifest_path "${key}")" || return 1
  [ -f "${file}" ] || return 0

  local tmp
  tmp="$(mktemp)"
  # Mantém todas as linhas EXCETO a que casa tipo + id
  grep -vP "^${type}\t${id}(\t|\$)" "${file}" 2>/dev/null > "${tmp}" || true
  mv "${tmp}" "${file}"
}

# manifest_is_empty(chave)
# Retorna 0 (verdadeiro) se o manifesto não existe ou não tem entradas.
manifest_is_empty() {
  local key="${1}"
  local file
  file="$(manifest_path "${key}")" || return 0
  [ -f "${file}" ] || return 0
  # Vazio se não houver nenhuma linha não-branca
  ! grep -q '[^[:space:]]' "${file}" 2>/dev/null
}

# =============================================================
# Funções de Reversão (para a funcionalidade de reversão)
# =============================================================
# Cada função revert_* desfaz um tipo de artefato registrado no manifesto, de
# forma idempotente e conservadora. Operações destrutivas passam por
# confirm_destructive. revert_apply itera o manifesto na ordem segura.
#
# Variáveis de controle (ambiente):
#   REVERT_DRY_RUN=1    -> apenas lista o que seria feito, sem executar
#   REVERT_ASSUME_YES=1 -> responde "sim" automaticamente às confirmações
#                          (NÃO afeta a proteção de www-data, que exige flag
#                           dedicada REVERT_ALLOW_WWW_DATA=1)

# confirm_destructive(descricao)
# Exibe o que será afetado e pede confirmação. Em dry-run, nunca confirma (0=sim).
# Com REVERT_ASSUME_YES=1, confirma sem perguntar.
# Retorno: 0 se confirmado, 1 caso contrário.
confirm_destructive() {
  local descricao="${1}"

  if [ "${REVERT_DRY_RUN:-0}" = "1" ]; then
    echo "  ${YELLOW}[dry-run]${NO_COLOR} seria afetado: ${descricao}"
    return 1
  fi

  if [ "${REVERT_ASSUME_YES:-0}" = "1" ]; then
    return 0
  fi

  echo ""
  echo "  ${RED}ATENÇÃO (operação destrutiva):${NO_COLOR} ${descricao}"
  local _resp
  # Lê do stdin. O laço de revert_apply itera o manifesto por um descritor
  # dedicado (fd 3), deixando o stdin (fd 0) livre para esta confirmação falar
  # com o usuário / receber a resposta alimentada pelos testes.
  read -rp "  Confirmar? [s/N]: " _resp
  _resp="${_resp:-N}"
  [[ "${_resp}" =~ ^[sS]$ ]]
}

# _dry() — true quando em modo dry-run
_dry() { [ "${REVERT_DRY_RUN:-0}" = "1" ]; }

# _need_sudo(caminho)
# Retorna 0 (precisa de sudo) se o usuário NÃO tem permissão de escrita no
# diretório que contém o caminho; 1 caso contrário. Evita usar sudo (e pedir
# senha) para remover artefatos no $HOME do usuário, como o venv e o SUAP_DIR
# em desenvolvimento. Se já estamos como root, nunca precisa de sudo.
_need_sudo() {
  local path="${1}"
  [ "${EUID:-$(id -u)}" -eq 0 ] && return 1
  local parent
  parent="$(dirname "${path}")"
  # Se o diretório pai é gravável pelo usuário, não precisa de sudo
  [ -w "${parent}" ] && return 1
  return 0
}

# _rm_path(flags, caminho)
# Remove usando sudo apenas quando necessário (artefatos de sistema).
_rm_path() {
  local flags="${1}" path="${2}"
  if _need_sudo "${path}"; then
    sudo rm "${flags}" "${path}"
  else
    rm "${flags}" "${path}"
  fi
}

# revert_file(caminho)
# Remove um arquivo criado pela instalação (idempotente).
revert_file() {
  local path="${1}"
  if [ ! -e "${path}" ]; then
    msg_skip "Arquivo já ausente: ${path}"
    return 0
  fi
  if _dry; then echo "  [dry-run] removeria arquivo: ${path}"; return 0; fi
  msg_action "Removendo arquivo: ${path}"
  _rm_path -f "${path}"
}

# revert_symlink(link, [alvo_restaurar])
# Remove um symlink criado pela instalação. Se alvo_restaurar for informado,
# recria o link original (ex.: Nginx sites-enabled/default).
revert_symlink() {
  local link="${1}" restore_target="${2:-}"
  if [ -L "${link}" ]; then
    if _dry; then echo "  [dry-run] removeria symlink: ${link}"; else
      msg_action "Removendo symlink: ${link}"
      _rm_path -f "${link}"
    fi
  else
    msg_skip "Symlink já ausente: ${link}"
  fi
  if [ -n "${restore_target}" ] && [ ! -e "${restore_target}" ]; then
    if _dry; then echo "  [dry-run] restauraria symlink original -> ${restore_target}"; else
      msg_action "Restaurando symlink original: ${restore_target}"
      if _need_sudo "${link}"; then sudo ln -sf "${restore_target}" "${link}"; else ln -sf "${restore_target}" "${link}"; fi
    fi
  fi
}

# revert_binary(caminho)
# Remove um binário instalado manualmente (ex.: /usr/local/bin/wkhtmltopdf).
revert_binary() {
  local path="${1}"
  if [ ! -e "${path}" ]; then
    msg_skip "Binário já ausente: ${path}"
    return 0
  fi
  if _dry; then echo "  [dry-run] removeria binário: ${path}"; return 0; fi
  msg_action "Removendo binário: ${path}"
  _rm_path -f "${path}"
}

# revert_dir(caminho, [--destructive])
# Remove um diretório criado pela instalação. Com --destructive (contém dados do
# usuário), passa por confirm_destructive.
revert_dir() {
  local path="${1}" flag="${2:-}"
  if [ ! -d "${path}" ]; then
    msg_skip "Diretório já ausente: ${path}"
    return 0
  fi
  if [ "${flag}" = "--destructive" ]; then
    if ! confirm_destructive "remover o diretório ${path} e todo o seu conteúdo"; then
      msg_skip "Diretório preservado: ${path}"
      return 0
    fi
  fi
  if _dry; then echo "  [dry-run] removeria diretório: ${path}"; return 0; fi
  msg_action "Removendo diretório: ${path}"
  _rm_path -rf "${path}"
}

# revert_package(pkg)
# Desinstala um pacote via gerenciador da DISTRO_TYPE. SEMPRE exige confirmação
# (pacotes podem ser compartilhados), salvo REVERT_ASSUME_YES=1.
revert_package() {
  local pkg="${1}"
  if ! is_pkg_installed "${pkg}"; then
    msg_skip "Pacote já ausente: ${pkg}"
    return 0
  fi
  if ! confirm_destructive "desinstalar o pacote de sistema '${pkg}'"; then
    msg_skip "Pacote preservado: ${pkg}"
    return 0
  fi
  if _dry; then echo "  [dry-run] desinstalaria pacote: ${pkg}"; return 0; fi
  msg_action "Desinstalando pacote: ${pkg}"
  case "${DISTRO_TYPE}" in
    deb)  sudo apt-get remove -y "${pkg}" ;;
    rpm)  sudo dnf remove -y "${pkg}" ;;
    arch) sudo pacman -Rns --noconfirm "${pkg}" ;;
    macos) brew uninstall "${pkg}" ;;
  esac
}

# revert_service(nome, [meta])
# Para e/ou desabilita um serviço conforme meta ("started", "enabled" ou ambos),
# revertendo apenas o que a rotina ativou. NÃO desinstala o serviço (preservação
# de serviço compartilhado — o pacote, se registrado, é tratado por revert_package).
revert_service() {
  local svc="${1}" meta="${2:-started enabled}"
  if [ "${DISTRO_TYPE}" = "macos" ]; then
    msg_skip "Gerência de serviço não se aplica ao macOS: ${svc}"
    return 0
  fi
  if [[ "${meta}" == *started* ]]; then
    if _dry; then echo "  [dry-run] pararia serviço: ${svc}"; else
      msg_action "Parando serviço: ${svc}"
      sudo systemctl stop "${svc}" 2>/dev/null || true
    fi
  fi
  if [[ "${meta}" == *enabled* ]]; then
    if _dry; then echo "  [dry-run] desabilitaria serviço: ${svc}"; else
      msg_action "Desabilitando serviço: ${svc}"
      sudo systemctl disable "${svc}" 2>/dev/null || true
    fi
  fi
}

# revert_user(nome)
# Remove um usuário de sistema criado pela instalação. www-data é protegido por
# padrão (só removido com REVERT_ALLOW_WWW_DATA=1 e confirmação).
revert_user() {
  local user="${1}"
  if ! getent passwd "${user}" &>/dev/null; then
    msg_skip "Usuário já ausente: ${user}"
    return 0
  fi
  if [ "${user}" = "www-data" ] && [ "${REVERT_ALLOW_WWW_DATA:-0}" != "1" ]; then
    msg_skip "Usuário www-data preservado por padrão (defina REVERT_ALLOW_WWW_DATA=1 para remover)"
    return 0
  fi
  if ! confirm_destructive "remover o usuário de sistema '${user}'"; then
    msg_skip "Usuário preservado: ${user}"
    return 0
  fi
  if _dry; then echo "  [dry-run] removeria usuário: ${user}"; return 0; fi
  msg_action "Removendo usuário: ${user}"
  sudo userdel "${user}" 2>/dev/null || true
}

# revert_pg_db(nome)
# Executa DROP DATABASE (destrutivo — exige confirmação).
revert_pg_db() {
  local db="${1}"
  if ! confirm_destructive "APAGAR o banco de dados PostgreSQL '${db}' (perda de dados irreversível)"; then
    msg_skip "Banco de dados preservado: ${db}"
    return 0
  fi
  if _dry; then echo "  [dry-run] executaria DROP DATABASE ${db}"; return 0; fi
  msg_action "Removendo banco de dados: ${db}"
  sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${db};" || true
}

# revert_pg_user(nome)
# Executa DROP ROLE (exige confirmação).
revert_pg_user() {
  local role="${1}"
  if ! confirm_destructive "remover o usuário (role) PostgreSQL '${role}'"; then
    msg_skip "Role preservada: ${role}"
    return 0
  fi
  if _dry; then echo "  [dry-run] executaria DROP ROLE ${role}"; return 0; fi
  msg_action "Removendo role: ${role}"
  sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP ROLE IF EXISTS ${role};" || true
}

# revert_file_lines(arquivo, marcador)
# Remove do arquivo o bloco de linhas que contêm o marcador sentinela inserido
# pela instalação (ex.: regras adicionadas em pg_hba.conf).
revert_file_lines() {
  local file="${1}" marker="${2}"
  if [ ! -f "${file}" ]; then
    msg_skip "Arquivo já ausente: ${file}"
    return 0
  fi
  if ! grep -qF "${marker}" "${file}" 2>/dev/null; then
    msg_skip "Nenhuma linha com o marcador em ${file}"
    return 0
  fi
  if _dry; then echo "  [dry-run] removeria linhas com marcador '${marker}' de ${file}"; return 0; fi
  msg_action "Removendo linhas inseridas em ${file}"
  local tmp
  tmp="$(mktemp)"
  grep -vF "${marker}" "${file}" > "${tmp}" 2>/dev/null || true
  sudo cp "${tmp}" "${file}"
  rm -f "${tmp}"
}

# revert_repo_added(caminho)
# Remove uma fonte de repositório/keyring adicionada pela instalação.
revert_repo_added() {
  local path="${1}"
  revert_file "${path}"
}

# _revert_dispatch(chave, tipo, id, meta)
# Despacha uma entrada do manifesto para a função revert_* adequada.
_revert_dispatch() {
  local key="${1}" type="${2}" id="${3}" meta="${4:-}"
  case "${type}" in
    service)     revert_service "${id}" "${meta:-started enabled}" ;;
    pg_db)       revert_pg_db "${id}" ;;
    pg_user)     revert_pg_user "${id}" ;;
    file_lines)  revert_file_lines "${id}" "${meta}" ;;
    file)        revert_file "${id}" ;;
    symlink)     revert_symlink "${id}" "${meta}" ;;
    binary)      revert_binary "${id}" ;;
    dir)         if [ "${meta}" = "user-data" ]; then revert_dir "${id}" --destructive; else revert_dir "${id}"; fi ;;
    package)     revert_package "${id}" ;;
    user)        revert_user "${id}" ;;
    repo_added)  revert_repo_added "${id}" ;;
    *)           msg_error "Tipo de artefato desconhecido no manifesto: ${type}"; return 1 ;;
  esac
}

# _revert_type_order(tipo) -> número de prioridade (menor = mais cedo)
# Ordem segura de reversão (ver design): serviços primeiro, pacotes/usuário por último.
_revert_type_order() {
  case "${1}" in
    service)    echo 1 ;;
    pg_db)      echo 2 ;;
    pg_user)    echo 3 ;;
    file_lines) echo 4 ;;
    file)       echo 5 ;;
    symlink)    echo 6 ;;
    binary)     echo 7 ;;
    dir)        echo 8 ;;
    package)    echo 9 ;;
    user)       echo 10 ;;
    repo_added) echo 11 ;;
    *)          echo 99 ;;
  esac
}

# revert_apply(chave, [--dry-run])
# Itera as entradas do manifesto na ordem segura, despacha para revert_*, e ao
# sucesso remove a entrada do manifesto. Trata manifesto vazio. Imprime resumo.
revert_apply() {
  local key="${1}"
  if [ "${2:-}" = "--dry-run" ]; then
    export REVERT_DRY_RUN=1
  fi

  if manifest_is_empty "${key}"; then
    msg_skip "Nada registrado para reverter em '${key}'."
    return 0
  fi

  # Lê as entradas e ordena por prioridade de tipo (dir do mais profundo p/ raso)
  local -a lines=()
  local line
  while IFS= read -r line; do
    [ -z "${line}" ] && continue
    lines+=("${line}")
  done < <(manifest_entries "${key}")

  # Ordenação: prioridade do tipo asc; para 'dir', profundidade desc (mais longo primeiro)
  local -a sortable=()
  for line in "${lines[@]}"; do
    local t="${line%%$'\t'*}"
    local rest="${line#*$'\t'}"
    local id="${rest%%$'\t'*}"
    local prio depth
    prio="$(_revert_type_order "${t}")"
    depth=$(echo -n "${id}" | tr -cd '/' | wc -c)
    # chave de ordenação: prio (2 dígitos) + profundidade invertida (dir) + linha
    if [ "${t}" = "dir" ]; then
      printf '%02d\t%03d\t%s\n' "${prio}" "$((999 - depth))" "${line}"
    else
      printf '%02d\t000\t%s\n' "${prio}" "${line}"
    fi
    sortable+=("")  # placeholder (não usado)
  done > /tmp/_revert_sort_$$ 2>/dev/null

  local failures=0 removed=0
  local sortline
  # Itera a lista ordenada pelo descritor 3, mantendo o stdin (fd 0) livre para
  # as confirmações interativas (confirm_destructive) lerem do teclado/testes.
  local _sorted="/tmp/_revert_sorted_$$"
  sort -t$'\t' -k1,1n -k2,2n /tmp/_revert_sort_$$ 2>/dev/null > "${_sorted}"
  while IFS= read -r sortline <&3; do
    [ -z "${sortline}" ] && continue
    # Remove as duas colunas de ordenação (prio, depth)
    local entry="${sortline#*$'\t'}"; entry="${entry#*$'\t'}"
    local type id meta
    type="${entry%%$'\t'*}"
    local r1="${entry#*$'\t'}"
    id="${r1%%$'\t'*}"
    meta="${r1#*$'\t'}"
    [ "${meta}" = "${id}" ] && meta=""

    if _revert_dispatch "${key}" "${type}" "${id}" "${meta}"; then
      if ! _dry; then
        manifest_remove_entry "${key}" "${type}" "${id}"
        removed=$((removed + 1))
      fi
    else
      failures=$((failures + 1))
      msg_error "Falha ao reverter ${type} '${id}' (mantido no manifesto)."
    fi
  done 3< "${_sorted}"

  rm -f /tmp/_revert_sort_$$ "${_sorted}"

  echo ""
  if _dry; then
    msg_action "Pré-visualização (dry-run) de '${key}' concluída. Nenhuma alteração foi feita."
    unset REVERT_DRY_RUN
  else
    msg_action "Reversão de '${key}' concluída: ${removed} artefato(s) revertido(s), ${failures} falha(s)."
  fi
  [ "${failures}" -eq 0 ]
}

# resolve_suap_deploy_dir()
# Ecoa o diretório do repositório suap_deploy: SUAP_DEPLOY_DIR, ou ao lado de
# SUAP_DIR, ou ~/Projetos/suap_deploy. Mesma regra de docker/prod/docker-setup.sh.
resolve_suap_deploy_dir() {
  local dir="${SUAP_DEPLOY_DIR:-}"
  if [ -z "${dir}" ]; then
    if [ -n "${SUAP_DIR:-}" ]; then
      dir="$(dirname "$(eval echo "${SUAP_DIR}")")/suap_deploy"
    else
      dir="${HOME}/Projetos/suap_deploy"
    fi
  fi
  eval echo "${dir}"
}

# ensure_suap_deploy_dirs(dir_do_suap_deploy)
# Garante os diretórios de runtime do suap_deploy e as permissões que os containers
# exigem. Web, Celery e pdfprinter rodam como www-data (UID/GID 33): se deploy/ (ou
# deploy/media/tmp) pertencer a outro usuário, o Celery falha com
# "PermissionError ... /opt/suap/deploy/media/tmp/pymp-*". NUNCA troque o dono para
# o usuário atual. Mesma regra do scripts/setup.sh do suap_deploy: chown 33:33 (root
# ou sudo), com fallback para chmod o+rwX.
# Em deploy/media grande (ou em NFS) o chown -R pode demorar.
ensure_suap_deploy_dirs() {
  local root="${1}" d="${1}/deploy" sub
  for sub in logs/nginx logs/suap backup sessions media/tmp pdf/tmp; do
    mkdir -p "${d}/${sub}" 2>/dev/null || sudo mkdir -p "${d}/${sub}" || {
      msg_error "Não foi possível criar ${d}/${sub}."
      return 1
    }
  done
  if [ ! -f "${d}/status.txt" ]; then
    echo 'healthy' > "${d}/status.txt" 2>/dev/null || echo 'healthy' | sudo tee "${d}/status.txt" >/dev/null
  fi
  if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    chown -R 33:33 "${d}" && msg_action "deploy/ com dono 33:33 (www-data)"
  elif sudo chown -R 33:33 "${d}"; then
    msg_action "deploy/ com dono 33:33 (www-data) via sudo"
  else
    chmod -R o+rwX "${d}" 2>/dev/null \
      && msg_skip "Sem root/sudo: deploy/ liberado com o+rwX (o www-data grava via 'other')." \
      || { msg_error "Não foi possível ajustar as permissões de ${d}. Rode: sudo chown -R 33:33 ${d}"; return 1; }
  fi
  # O Nginx do container grava logs com outro usuário
  chmod -R 777 "${d}/logs/nginx" 2>/dev/null || sudo chmod -R 777 "${d}/logs/nginx" 2>/dev/null || true
  return 0
}

# msg_suap_deploy_missing(dir)
# Mensagem padrão quando o suap_deploy não existe no caminho resolvido, com os dois remédios.
msg_suap_deploy_missing() {
  msg_error "suap_deploy não encontrado em ${1}."
  msg_error "Neste servidor ainda não instalado: rode 'suap-setup menu' (ou 'bash setup.sh') e escolha 'SUAP prod (suap_deploy)' (grupo Via Docker): ele pergunta o diretório e a URL do repositório, clona o suap_deploy e executa o 'make setup'. Ao final, saia do menu dele (0)."
  msg_error "Já instalado em outro caminho: defina-o no .env do suap-setup, ex.: echo 'SUAP_DEPLOY_DIR=/opt/suap_deploy' >> \"\$(suap-setup config path | head -n 1)\""
}

# =============================================================================
# Stacks Docker Compose (Redis, PostgreSQL, Dockhand, Arcane)
# =============================================================================
# Cada serviço vive em ${DOCKER_STACKS_DIR:-/opt/docker}/<nome>/ com:
#   compose.yaml  gerado pelo script de setup (fonte da verdade: variáveis + .env)
#   .env          valores do stack (senhas/chaves), permissão 600
# Volumes têm nome explícito no compose para reaproveitar os criados antes pelos
# scripts baseados em 'docker run'.

# stack_init(nome)
# Define STACK_DIR, STACK_ENV e STACK_FILE; cria o diretório (sudo se preciso).
stack_init() {
  local nome="${1}"
  local base="${DOCKER_STACKS_DIR:-/opt/docker}"
  STACK_DIR="${base}/${nome}"
  STACK_ENV="${STACK_DIR}/.env"
  STACK_FILE="${STACK_DIR}/compose.yaml"
  if [ ! -d "${STACK_DIR}" ]; then
    msg_action "Criando ${STACK_DIR}..."
    mkdir -p "${STACK_DIR}" 2>/dev/null || sudo mkdir -p "${STACK_DIR}"
  fi
  if [ ! -w "${STACK_DIR}" ]; then
    sudo chown -R "$(id -u):$(id -g)" "${STACK_DIR}"
  fi
}

# stack_env_load(chave...)
# Para cada chave ainda não definida no ambiente, lê o valor de ${STACK_ENV}
# (formato CHAVE='valor'). Precedência: ambiente > .env do stack > padrão do script.
stack_env_load() {
  local key val
  [ -f "${STACK_ENV}" ] || return 0
  for key in "$@"; do
    if [ -z "${!key:-}" ]; then
      val="$(sed -n "s/^${key}='\(.*\)'$/\1/p" "${STACK_ENV}" | head -n1)"
      [ -n "${val}" ] && export "${key}=${val}"
    fi
  done
  return 0
}

# stack_env_write(chave...)
# Grava ${STACK_ENV} (chmod 600) com CHAVE='valor' para cada chave informada.
# Valores com aspas simples ou quebra de linha são recusados.
stack_env_write() {
  local key val tmp
  tmp="$(mktemp)"
  for key in "$@"; do
    val="${!key:-}"
    if [[ "${val}" == *"'"* || "${val}" == *$'\n'* ]]; then
      msg_error "O valor de ${key} não pode conter aspas simples nem quebra de linha."
      rm -f "${tmp}"
      return 1
    fi
    printf "%s='%s'\n" "${key}" "${val}" >> "${tmp}"
  done
  chmod 600 "${tmp}"
  mv "${tmp}" "${STACK_ENV}"
}

# host_timezone
# Imprime o fuso horário do host (ex.: America/Fortaleza); UTC se não detectar.
host_timezone() {
  local tz=""
  if command -v timedatectl &>/dev/null; then
    tz="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
  fi
  if [ -z "${tz}" ] && [ -L /etc/localtime ]; then
    tz="$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||')"
  fi
  [[ "${tz}" =~ ^[A-Za-z0-9_+/-]+$ ]] || tz="UTC"
  printf '%s' "${tz}"
}

# stack_compose(nome-do-projeto, args...)
# Executa 'docker compose' no stack atual (STACK_FILE/STACK_ENV).
stack_compose() {
  local project="${1}"; shift
  docker compose --project-name "${project}" --env-file "${STACK_ENV}" -f "${STACK_FILE}" "$@"
}

# stack_adopt_legacy(container, projeto)
# Se existir um container com esse nome que NÃO foi criado pelo compose (criado
# antes por 'docker run'), oferece removê-lo para que o compose assuma. Os volumes
# são preservados. Retorna 1 se o usuário recusar.
stack_adopt_legacy() {
  local container="${1}" project="${2}" label
  docker inspect "${container}" &>/dev/null || return 0
  label="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "${container}" 2>/dev/null || true)"
  [ "${label}" = "${project}" ] && return 0
  echo ""
  msg_skip "O container '${container}' existe e foi criado fora do compose (docker run)."
  echo "  Para gerenciá-lo pelo compose ele será removido e recriado; volumes e dados são preservados."
  local resp
  read -rp "  Migrar agora? [s/N]: " resp
  if [[ "${resp:-N}" =~ ^[sS]$ ]]; then
    docker rm -f "${container}" >/dev/null || { msg_error "Falha ao remover '${container}'."; return 1; }
    return 0
  fi
  msg_error "Migração recusada. Remova o container manualmente (docker rm -f ${container}) e rode novamente."
  return 1
}

# stack_revert(nome, projeto, container, volume, imagem)
# (volume vazio = stack sem volume de dados, ex.: HAProxy)
# Reversão padrão de um stack: derruba o compose (ou remove o container legado),
# e pede confirmação para apagar volume, imagem e o diretório do stack. O
# diretório (que guarda senhas/chaves) é preservado enquanto o volume existir.
# Suporta REVERT_DRY_RUN=1 e REVERT_ASSUME_YES=1.
stack_revert() {
  local nome="${1}" project="${2}" container="${3}" volume="${4}" image="${5}"
  local base="${DOCKER_STACKS_DIR:-/opt/docker}"
  local dir="${base}/${nome}"

  if command -v docker &>/dev/null; then
    if [ -f "${dir}/compose.yaml" ] && docker compose version &>/dev/null; then
      if _dry; then
        echo "  ${YELLOW}[dry-run]${NO_COLOR} executaria: docker compose down em ${dir}"
      else
        msg_action "Parando e removendo o stack ${nome}..."
        docker compose --project-name "${project}" --env-file "${dir}/.env" -f "${dir}/compose.yaml" down --remove-orphans \
          || { msg_error "Falha em 'docker compose down'."; return 1; }
      fi
    elif docker ps -a --filter "name=^${container}$" --format '{{.Names}}' | grep -q "^${container}$"; then
      if _dry; then
        echo "  ${YELLOW}[dry-run]${NO_COLOR} removeria o container ${container}"
      else
        msg_action "Removendo container ${container}..."
        docker rm -f "${container}" >/dev/null || { msg_error "Falha ao remover ${container}."; return 1; }
      fi
    else
      msg_skip "Container ${container} não existe."
    fi

    if [ -z "${volume}" ]; then
      :
    elif docker volume ls --format '{{.Name}}' | grep -q "^${volume}$"; then
      if confirm_destructive "APAGAR o volume Docker '${volume}' (dados do serviço, irreversível)"; then
        msg_action "Removendo volume ${volume}..."
        docker volume rm "${volume}" >/dev/null || msg_error "Falha ao remover o volume ${volume}."
      else
        msg_skip "Volume ${volume} preservado."
      fi
    else
      msg_skip "Volume ${volume} não existe."
    fi

    if docker image inspect "${image}" &>/dev/null; then
      if confirm_destructive "remover a imagem Docker '${image}'"; then
        msg_action "Removendo imagem ${image}..."
        docker rmi "${image}" >/dev/null 2>&1 || msg_error "Não foi possível remover a imagem ${image} (em uso?)."
      else
        msg_skip "Imagem ${image} preservada."
      fi
    else
      msg_skip "Imagem ${image} não existe."
    fi
  else
    msg_skip "Docker não encontrado. Pulando container, volume e imagem."
  fi

  if [ -d "${dir}" ]; then
    if [ -n "${volume}" ] && command -v docker &>/dev/null && docker volume ls --format '{{.Name}}' | grep -q "^${volume}$"; then
      msg_skip "Diretório ${dir} preservado (guarda a configuração e segredos que o volume ${volume} ainda usa)."
    else
      revert_dir "${dir}" --destructive
    fi
  fi
}
