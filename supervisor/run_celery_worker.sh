#!/bin/bash

# Determinar BASE_DIR a partir do local deste script
RUNNER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(dirname "$RUNNER_DIR")"

# Carregar variáveis centralizadas do .env
ENV_FILE="${BASE_DIR}/.env"
# Expande o valor de uma linha do .env SEM eval (não executa nada do conteúdo):
# remove aspas externas (aspas simples = literal), expande ${NOME} de variáveis já definidas, $HOME e ~/ inicial.
_env_expand() {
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
if [ -f "$ENV_FILE" ]; then
  while IFS='=' read -r key value; do
    [[ -z "$key" || "$key" =~ ^[[:space:]]*# ]] && continue
    key="${key//[[:space:]]/}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    export "$key=$(_env_expand "$value")"
  done < <(grep -v '^\s*#' "$ENV_FILE" | grep -v '^\s*$')
fi

# Defaults
: "${SUAP_DIR:=$BASE_DIR/suap}"
: "${VENV_DIR:=$BASE_DIR/venv}"
# Equivale ao "source activate": o código do SUAP pode chamar executáveis do venv pelo nome
export VIRTUAL_ENV="${VENV_DIR%/}"
export PATH="${VIRTUAL_ENV}/bin:${PATH}"

# Variáveis de execução
MAX_WORKERS=${CELERY_MAX_WORKERS:-5}
MIN_WORKERS=${CELERY_MIN_WORKERS:-2}
CELERY_QUEUE=${CELERY_QUEUE:-geral,beat}

# Opções opcionais (só entram se definidas no .env)
#   CELERY_MAX_MEMORY_PER_CHILD: KiB; recicla o processo filho ao passar do limite (ex.: 1500000 = ~1,5 GB)
#   CELERY_MAX_TASKS_PER_CHILD:  recicla o processo filho após N tarefas
#   CELERY_EXTRA_ARGS:           argumentos livres adicionais (ex.: "--events")
EXTRA_ARGS=()
[ -n "${CELERY_MAX_MEMORY_PER_CHILD:-}" ] && EXTRA_ARGS+=("--max-memory-per-child=${CELERY_MAX_MEMORY_PER_CHILD}")
[ -n "${CELERY_MAX_TASKS_PER_CHILD:-}" ] && EXTRA_ARGS+=("--max-tasks-per-child=${CELERY_MAX_TASKS_PER_CHILD}")
if [ -n "${CELERY_EXTRA_ARGS:-}" ]; then
  read -r -a _extra <<< "${CELERY_EXTRA_ARGS}"
  EXTRA_ARGS+=("${_extra[@]}")
fi
# Execução
echo "### Iniciando Celery Worker (${MIN_WORKERS}-${MAX_WORKERS} workers)"
cd "${SUAP_DIR}"
exec "${VENV_DIR}/bin/celery" -A suap worker --autoscale=$MAX_WORKERS,$MIN_WORKERS -l INFO -Q $CELERY_QUEUE \
  ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}
