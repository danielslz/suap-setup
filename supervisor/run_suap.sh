#!/bin/bash

# Determinar BASE_DIR a partir do local deste script
# O runner fica em $BASE_DIR/scripts/ — então BASE_DIR é o diretório pai
RUNNER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(dirname "$RUNNER_DIR")"

# Locale do sistema: o Supervisor pode iniciar o gunicorn sem LANG/LC_ALL do pt_BR. Lê (sem executar)
# /etc/default/locale (Debian/Ubuntu) ou /etc/locale.conf; o .env, carregado depois, pode sobrescrever.
for _loc in "${SUAP_LOCALE_FILE:-}" /etc/default/locale /etc/locale.conf; do
  if [ -n "$_loc" ] && [ -r "$_loc" ]; then
    while IFS='=' read -r _k _v; do
      case "$_k" in
        LANG | LANGUAGE | LC_[A-Z]*) export "$_k=${_v//[\"\']/}" ;;
      esac
    done < "$_loc"
    break
  fi
done
# Carregar variáveis centralizadas do .env (copiado pelo script de produção)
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

# Defaults (caso .env não defina)
: "${SUAP_DIR:=$BASE_DIR/suap}"
: "${VENV_DIR:=$BASE_DIR/venv}"
# Equivale ao "source activate": o código do SUAP pode chamar executáveis do venv pelo nome
export VIRTUAL_ENV="${VENV_DIR%/}"
export PATH="${VIRTUAL_ENV}/bin:${PATH}"

# Variáveis de execução
LOG_DIR=${BASE_DIR}/logs
LOG_FILE=${LOG_DIR}/gunicorn.log
TIMEOUT=600

NUM_WORKERS=${GUNICORN_WORKERS:-5}
NUM_THREADS=${GUNICORN_THREADS:-1}

# Detectar usuário de serviço
if id "www-data" &>/dev/null; then
  USER=www-data
  GROUP=www-data
elif id "nginx" &>/dev/null; then
  USER=nginx
  GROUP=nginx
else
  USER=$(whoami)
  GROUP=$(id -gn)
fi

# Execução
echo "### Iniciando Gunicorn (${NUM_WORKERS} workers, ${NUM_THREADS} threads)"
cd "${SUAP_DIR}"
exec "${VENV_DIR}/bin/gunicorn" suap.wsgi:application \
  -w $NUM_WORKERS --threads $NUM_THREADS -b :8000 \
  --user=$USER --group=$GROUP --log-level=info \
  --max-requests=2000 --max-requests-jitter=100 \
  --log-file=$LOG_FILE 2>>$LOG_FILE \
  --timeout=$TIMEOUT
