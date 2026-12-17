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

# Execução
echo "### Iniciando Celery Beat"
cd "${SUAP_DIR}"
exec "${VENV_DIR}/bin/celery" -A suap beat -l INFO --scheduler django_celery_beat.schedulers:DatabaseScheduler
