#!/usr/bin/env bats
# tests/unit/test_update.bats - lib/update-common.sh via wrapper deb/suap-update.sh com stubs no PATH
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    TD="$(mktemp -d)"
    STUBS="$TD/stubs"; mkdir -p "$STUBS"
    export CALLS="$TD/calls.log"; : > "$CALLS"
    export TD_PULLED="$TD/pulled" TD_SIG="$TD/sig"
    export BASE_DIR="$TD/base"
    mkdir -p "$BASE_DIR/suap/requirements" "$BASE_DIR/venv/bin" "$BASE_DIR/logs" "$TD/state"
    : > "$BASE_DIR/suap/requirements/production.txt"
    # git: registra e responde ao mínimo
    cat > "$STUBS/git" <<'S'
#!/bin/bash
echo "git $*" >> "$CALLS"
case "$1" in
  rev-parse)
    case "$*" in
      *"--abbrev-ref"*) echo main ;;
      *"--verify"*) exit 0 ;;
      *) if [ -n "${GIT_HEAD:-}" ]; then echo "$GIT_HEAD"; elif [ -f "$TD_PULLED" ]; then echo bbb222; else echo aaa111; fi ;;
    esac ;;
  pull) [ -z "${GIT_PULL_FAIL:-}" ] || exit 1; touch "$TD_PULLED" ;;
  fetch) [ -z "${GIT_FETCH_FAIL:-}" ] || exit 1 ;;
  rev-list) echo "${GIT_PENDING:-1}" ;;
  status) [ -z "${GIT_DIRTY:-}" ] || echo " M x" ;;
esac
exit 0
S
    for c in uv sudo chown; do
        printf '#!/bin/bash\necho "%s $*" >> "$CALLS"\nexit 0\n' "$c" > "$STUBS/$c"
    done
    # supervisorctl: "pid <prog>" devolve STUB_PID_<prog> (sem registrar); demais comandos são registrados
    cat > "$STUBS/supervisorctl" <<'S'
#!/bin/bash
if [ "$1" = "pid" ]; then
  v="STUB_PID_${2//[^A-Za-z0-9]/_}"
  [ -z "${!v:-}" ] || echo "${!v}"
  exit 0
fi
echo "supervisorctl $*" >> "$CALLS"
exit 0
S
    printf '#!/bin/bash\necho www-data:x:33:33\n' > "$STUBS/getent"
    printf '#!/bin/bash\necho 33\n' > "$STUBS/id"
    # python do venv: registra e falha se pip install pedido com PIP_FAIL
    cat > "$BASE_DIR/venv/bin/python" <<'S'
#!/bin/bash
[ "$*" != "-m pip --version" ] || { echo "pip ${PIP_VERSION:-25.2} from /x (python 3.12)"; exit 0; }
if [ "$*" = "-m pip list --format=freeze" ]; then
  if [ -n "${FLOWER_CHANGE:-}" ] && [ -f "$TD_SIG" ]; then echo "flower==2.0.0"; else echo "flower==1.0.0"; touch "$TD_SIG"; fi
  exit 0
fi
echo "python $*" >> "$CALLS"
[ -z "${PIP_FAIL:-}" ] || [ "$1 $2" != "-m pip" ] || exit 1
[ -z "${MIGRATE_FAIL:-}" ] || [ "$1 $2" != "manage.py migrate" ] || exit 1
[ -z "${COLLECT_FAIL:-}" ] || [ "$1 $2" != "manage.py collectstatic" ] || exit 1
exit 0
S
    chmod +x "$STUBS"/* "$BASE_DIR/venv/bin/python"
    touch "$BASE_DIR/venv/bin/pip"; chmod +x "$BASE_DIR/venv/bin/pip"
    export PATH="$STUBS:$PATH"
    export SUAP_SETUP_ENV_FILE="$TD/.env"
    export SUAP_SETUP_STATE_DIR="$TD/state"
    export SUAP_SETUP_NO_SUDO=1
    printf 'BASE_DIR=%s\nSUAP_DIR=%s/suap\nVENV_DIR=%s/venv\n' "$BASE_DIR" "$BASE_DIR" "$BASE_DIR" > "$SUAP_SETUP_ENV_FILE"
    W="${PROJECT_ROOT}/deb/suap-update.sh"
}
teardown() { rm -rf "$TD"; }
envset() { printf '%s\n' "$@" >> "$SUAP_SETUP_ENV_FILE"; }

@test "--help sai 0" {
    run bash "$W" --help
    assert_success
    assert_output --partial "--dry-run"
}
@test "opção desconhecida sai 1" {
    run bash "$W" --xpto
    assert_failure 1
}
@test "pip: usa python -m pip install -r e nunca chama uv" {
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q "python -m pip install -r $BASE_DIR/suap/requirements/production.txt" "$CALLS"
    ! grep -q '^uv ' "$CALLS"
}
@test "pyvenv.cfg com uv usa uv sync" {
    printf 'uv = 0.4\n' > "$BASE_DIR/venv/pyvenv.cfg"
    touch "$BASE_DIR/suap/pyproject.toml"
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q '^uv sync --group prod' "$CALLS"
    ! grep -q 'm pip' "$CALLS"
}
@test "SUAP_PYTHON_PKG=pip vence pyvenv.cfg com uv" {
    printf 'uv = 0.4\n' > "$BASE_DIR/venv/pyvenv.cfg"
    envset SUAP_PYTHON_PKG=pip
    run bash "$W" --yes --no-doctor
    assert_success
    ! grep -q '^uv ' "$CALLS"
}
@test "arquivo de requisitos: ordem production, prod, requirements.txt" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    : > "$BASE_DIR/suap/requirements.txt"
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q "pip install -r $BASE_DIR/suap/requirements.txt" "$CALLS"
}
@test "sem arquivo de requisitos e sem uv: erro claro" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "requisitos"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "papel app: collectstatic por padrão; migrate e sync_permissions só se pedidos; só programa suap" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor
    assert_success
    ! grep -q 'manage.py migrate' "$CALLS"
    assert_output --partial "Migrate pulado"
    grep -q 'manage.py collectstatic --noinput' "$CALLS"
    ! grep -q sync_permissions "$CALLS"
    grep -qx 'supervisorctl stop suap' "$CALLS"
    grep -qx 'supervisorctl start suap' "$CALLS"
}
@test "papel celery: nunca migrate; sem collectstatic por padrão; Flower não é reiniciado" {
    envset SUAP_NODE_ROLE=celery
    run bash "$W" --yes --no-doctor --migrate --sync-permissions
    assert_success
    ! grep -q 'manage.py' "$CALLS"
    grep -qx 'supervisorctl stop celery_worker celery_beat' "$CALLS"
    grep -qx 'supervisorctl start celery_worker celery_beat' "$CALLS"
    assert_output --partial "não se aplicam"
}
@test "papel nginx: erro orientando o doctor" {
    envset SUAP_NODE_ROLE=nginx
    run bash "$W" --yes
    assert_failure 1
    assert_output --partial "doctor"
}
@test "sem papel: legado usa stop all/start all" {
    run bash "$W" --yes --no-doctor
    assert_success
    grep -qx 'supervisorctl stop all' "$CALLS"
    grep -qx 'supervisorctl start all' "$CALLS"
}
@test "flag vence SUAP_UPDATE_* do .env" {
    envset SUAP_UPDATE_MIGRATE=yes SUAP_UPDATE_SYNC_PERMISSIONS=yes
    run bash "$W" --yes --no-doctor --no-migrate --no-sync-permissions
    assert_success
    ! grep -q 'manage.py migrate' "$CALLS"
    ! grep -q sync_permissions "$CALLS"
}
@test "SUAP_UPDATE_SYNC_PERMISSIONS=yes do .env executa sync_permissions" {
    envset SUAP_UPDATE_SYNC_PERMISSIONS=yes
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q 'manage.py sync_permissions' "$CALLS"
}
@test "estado de rollback é gravado antes do pull" {
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q '^commit=aaa111$' "$TD/state/update-rollback"
    grep -q '^branch=main$' "$TD/state/update-rollback"
}
@test "falha do git pull reinicia programas e sai 1" {
    envset SUAP_NODE_ROLE=app
    GIT_PULL_FAIL=1 run bash "$W" --yes --no-doctor
    assert_failure 1
    grep -qx 'supervisorctl start suap' "$CALLS"
    ! grep -q 'm pip' "$CALLS"
}
@test "falha das dependências reinicia programas e sai 1" {
    PIP_FAIL=1 run bash "$W" --yes --no-doctor
    assert_failure 1
    grep -qx 'supervisorctl start all' "$CALLS"
    ! grep -q 'manage.py' "$CALLS"
}
@test "--rollback restaura o commit salvo e avisa sobre migrações" {
    printf 'commit=bbb222\nbranch=main\ntimestamp=x\n' > "$TD/state/update-rollback"
    run bash "$W" --rollback --no-doctor
    assert_success
    assert_output --partial "NÃO foram revertidas"
    grep -q 'git reset -q --hard bbb222' "$CALLS"
    grep -q 'm pip install' "$CALLS"
}
@test "--rollback recusa árvore suja" {
    printf 'commit=bbb222\nbranch=main\n' > "$TD/state/update-rollback"
    GIT_DIRTY=1 run bash "$W" --rollback --no-doctor
    assert_failure 1
    ! grep -q 'reset' "$CALLS"
}
@test "--rollback sem estado falha" {
    run bash "$W" --rollback --no-doctor
    assert_failure 1
}
@test "--dry-run não executa comandos mutantes nem grava estado" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --dry-run
    assert_success
    assert_output --partial "DRY-RUN: supervisorctl stop suap"
    ! grep -Eq '^(supervisorctl|uv|chown) |^git (pull|reset|checkout|fetch)|python ' "$CALLS"
    [ ! -e "$TD/state/update-rollback" ]
}
@test "pip com pyproject.toml e grupo prod: pip install . --group prod" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    printf '[project]\nname = "suap"\n\n[dependency-groups]\nprod = ["gunicorn"]\n' > "$BASE_DIR/suap/pyproject.toml"
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q "python -m pip install . --group prod" "$CALLS"
    ! grep -q '^uv ' "$CALLS"
}
@test "pip com pyproject.toml: SUAP_PIP_GROUP muda o grupo" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    printf '[dependency-groups]\nproducao = ["gunicorn"]\n' > "$BASE_DIR/suap/pyproject.toml"
    envset SUAP_PIP_GROUP=producao
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q "pip install . --group producao" "$CALLS"
}
@test "pip com pyproject.toml e pip antigo: erro claro antes de parar serviços" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    printf '[dependency-groups]\nprod = ["gunicorn"]\n' > "$BASE_DIR/suap/pyproject.toml"
    PIP_VERSION=24.0 run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "25.1"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "pip com pyproject.toml e --dry-run: só mostra o comando" {
    rm "$BASE_DIR/suap/requirements/production.txt"
    printf '[dependency-groups]\nprod = ["gunicorn"]\n' > "$BASE_DIR/suap/pyproject.toml"
    run bash "$W" --yes --no-doctor --dry-run
    assert_success
    assert_output --partial "DRY-RUN: $BASE_DIR/venv/bin/python -m pip install . --group prod"
    ! grep -q "pip install" "$CALLS"
}
@test "--ref: busca tags e faz checkout da referência" {
    run bash "$W" --yes --no-doctor --ref v1.2.3
    assert_success
    grep -q 'git fetch --tags' "$CALLS"
    grep -q 'git checkout v1.2.3' "$CALLS"
}
@test "--ref sem valor sai 1 sem parar serviços" {
    run bash "$W" --yes --no-doctor --ref
    assert_failure 1
    assert_output --partial "--ref requer"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "falha no git fetch inicial sai 1 antes de parar qualquer serviço" {
    GIT_FETCH_FAIL=1 run bash "$W" --yes --no-doctor --ref v1.2.3
    assert_failure 1
    assert_output --partial "Nenhum serviço foi parado"
    ! grep -q 'supervisorctl' "$CALLS"
}
@test "falha do migrate com --yes aborta, restaura o código e reinicia" {
    envset SUAP_NODE_ROLE=app
    MIGRATE_FAIL=1 run bash "$W" --yes --no-doctor --migrate
    assert_failure 1
    assert_output --partial "migrate falhou"
    grep -q 'git reset -q --hard aaa111' "$CALLS"
    grep -qx 'supervisorctl start suap' "$CALLS"
    ! grep -q 'collectstatic' "$CALLS"
}
@test "falha das dependências depois do pull restaura o commit anterior" {
    PIP_FAIL=1 run bash "$W" --yes --no-doctor
    assert_failure 1
    grep -q 'git reset -q --hard aaa111' "$CALLS"
}
@test "papel inválido no .env sai 1 sem parar serviços" {
    envset SUAP_NODE_ROLE=banco
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "inválido"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "uv sem pyproject.toml: uv pip install -r no arquivo de requisitos" {
    printf 'uv = 0.4\n' > "$BASE_DIR/venv/pyvenv.cfg"
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q "uv pip install --python $BASE_DIR/venv/bin/python -r $BASE_DIR/suap/requirements/production.txt" "$CALLS"
    ! grep -q 'm pip' "$CALLS"
}
@test "uv sem pyproject.toml nem requisitos: erro claro antes de parar serviços" {
    printf 'uv = 0.4\n' > "$BASE_DIR/venv/pyvenv.cfg"
    rm "$BASE_DIR/suap/requirements/production.txt"
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "pyproject.toml"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "uv fora do PATH é encontrado em ~/.local/bin" {
    rm "$STUBS/uv"
    if PATH="$STUBS:/usr/bin:/bin" command -v uv > /dev/null 2>&1; then skip "uv instalado no sistema de teste"; fi
    mkdir -p "$TD/home/.local/bin"
    printf '#!/bin/bash\necho "uv-home $*" >> "$CALLS"\n' > "$TD/home/.local/bin/uv"; chmod +x "$TD/home/.local/bin/uv"
    printf 'uv = 0.4\n' > "$BASE_DIR/venv/pyvenv.cfg"
    touch "$BASE_DIR/suap/pyproject.toml"
    HOME="$TD/home" PATH="$STUBS:/usr/bin:/bin" run bash "$W" --yes --no-doctor
    assert_success
    grep -q 'uv-home sync --group prod' "$CALLS"
}
@test "sem root, reexecuta com sudo preservando os argumentos" {
    [ "$EUID" -ne 0 ] || skip "executando como root"
    unset SUAP_SETUP_NO_SUDO
    run bash "$W" --yes --no-doctor --no-migrate
    assert_success
    assert_output --partial "Elevando permissões"
    grep -qx "sudo bash $W --yes --no-doctor --no-migrate" "$CALLS"
    ! grep -q 'supervisorctl' "$CALLS"
}
@test "--dry-run não reexecuta com sudo" {
    [ "$EUID" -ne 0 ] || skip "executando como root"
    unset SUAP_SETUP_NO_SUDO
    run bash "$W" --dry-run --yes --no-doctor
    assert_success
    ! grep -q '^sudo ' "$CALLS"
}
@test "papel celery: --collectstatic executa só o collectstatic" {
    envset SUAP_NODE_ROLE=celery
    run bash "$W" --yes --no-doctor --collectstatic --migrate
    assert_success
    grep -q 'manage.py collectstatic --noinput' "$CALLS"
    ! grep -q 'manage.py migrate' "$CALLS"
}
@test "papel celery: SUAP_UPDATE_COLLECTSTATIC=yes do .env executa o collectstatic" {
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q 'manage.py collectstatic --noinput' "$CALLS"
}
@test "falha do collectstatic com --yes aborta, restaura o código e reinicia" {
    envset SUAP_NODE_ROLE=app
    COLLECT_FAIL=1 run bash "$W" --yes --no-doctor --collectstatic
    assert_failure 1
    assert_output --partial "collectstatic falhou"
    grep -q 'git reset -q --hard aaa111' "$CALLS"
    grep -qx 'supervisorctl start suap' "$CALLS"
}
# ---------- hook pós-collectstatic ----------
mkhook() {
    HOOK="$TD/hook.sh"
    printf '#!/bin/bash\necho "hook role=$SUAP_UPDATE_ROLE old=$SUAP_UPDATE_OLD_COMMIT new=$SUAP_UPDATE_NEW_COMMIT dir=$(pwd) suap=$SUAP_DIR" >> "$CALLS"\n%s\n' "${1:-exit 0}" > "$HOOK"
    chmod 755 "$HOOK"
    envset "SUAP_UPDATE_POST_COLLECTSTATIC_HOOK=$HOOK"
}
@test "hook roda depois do collectstatic, no SUAP_DIR, com variáveis da atualização" {
    mkhook
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor
    assert_success
    assert_output --partial "hook pós-collectstatic"
    grep -q "hook role=celery old=aaa111 new=bbb222 dir=$BASE_DIR/suap suap=$BASE_DIR/suap" "$CALLS"
    [ "$(grep -n 'collectstatic' "$CALLS" | head -1 | cut -d: -f1)" -lt "$(grep -n '^hook ' "$CALLS" | head -1 | cut -d: -f1)" ]
}
@test "hook não roda se o collectstatic foi pulado" {
    mkhook
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor --no-collectstatic
    assert_success
    assert_output --partial "Hook pós-collectstatic não executado"
    ! grep -q '^hook ' "$CALLS"
}
@test "--no-hooks não roda o hook" {
    mkhook
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor --no-hooks
    assert_success
    grep -q 'manage.py collectstatic' "$CALLS"
    ! grep -q '^hook ' "$CALLS"
}
@test "falha do hook com --yes aborta, restaura o código e reinicia" {
    mkhook "exit 3"
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "falhou"
    grep -q 'git reset -q --hard aaa111' "$CALLS"
    grep -qx 'supervisorctl start celery_worker celery_beat' "$CALLS"
}
@test "hook inexistente ou não executável: erro antes de parar serviços" {
    envset "SUAP_UPDATE_POST_COLLECTSTATIC_HOOK=$TD/nao-existe.sh" SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "não existe ou não é executável"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "hook gravável por grupo/outros é recusado (roda como root)" {
    mkhook
    chmod 775 "$HOOK"
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "gravável por grupo/outros"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "--dry-run mostra o hook sem executá-lo" {
    mkhook
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_COLLECTSTATIC=yes
    run bash "$W" --yes --no-doctor --dry-run
    assert_success
    assert_output --partial "DRY-RUN: hook $HOOK"
    ! grep -q '^hook ' "$CALLS"
}
# ---------- Flower ----------
@test "Flower não é parado nem reiniciado quando as dependências dele não mudam" {
    envset SUAP_NODE_ROLE=celery
    run bash "$W" --yes --no-doctor
    assert_success
    ! grep -q 'celery_flower' "$CALLS"
    assert_output --partial "celery_flower não reiniciado"
}
@test "Flower é reiniciado quando flower/celery mudam de versão" {
    envset SUAP_NODE_ROLE=celery
    FLOWER_CHANGE=1 run bash "$W" --yes --no-doctor
    assert_success
    grep -qx 'supervisorctl restart celery_flower' "$CALLS"
    assert_output --partial "Dependências do Flower/Celery mudaram"
}
@test "--restart-flower inclui o Flower na parada e no início" {
    envset SUAP_NODE_ROLE=celery
    run bash "$W" --yes --no-doctor --restart-flower
    assert_success
    grep -qx 'supervisorctl stop celery_worker celery_beat celery_flower' "$CALLS"
    grep -qx 'supervisorctl start celery_worker celery_beat celery_flower' "$CALLS"
}
@test "SUAP_UPDATE_RESTART_FLOWER=yes do .env reinicia o Flower sempre" {
    envset SUAP_NODE_ROLE=celery SUAP_UPDATE_RESTART_FLOWER=yes
    run bash "$W" --yes --no-doctor
    assert_success
    grep -qx 'supervisorctl stop celery_worker celery_beat celery_flower' "$CALLS"
}
@test "papel app não é afetado pela regra do Flower" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor
    assert_success
    grep -qx 'supervisorctl stop suap' "$CALLS"
    refute_output --partial "celery_flower"
}
@test "--migrate executa o migrate no papel app" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor --migrate
    assert_success
    grep -q 'manage.py migrate' "$CALLS"
}
@test "SUAP_UPDATE_MIGRATE=yes no .env: esta VM sempre roda o migrate" {
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_MIGRATE=yes
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q 'manage.py migrate' "$CALLS"
}
@test "SUAP_UPDATE_MIGRATE=no no .env: a outra VM nunca roda o migrate; --migrate ainda vence" {
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_MIGRATE=no
    run bash "$W" --yes --no-doctor
    assert_success
    ! grep -q 'manage.py migrate' "$CALLS"
    : > "$CALLS"
    run bash "$W" --yes --no-doctor --migrate
    assert_success
    grep -q 'manage.py migrate' "$CALLS"
}
@test "sem papel (legado): migrate também só se pedido" {
    run bash "$W" --yes --no-doctor
    assert_success
    ! grep -q 'manage.py migrate' "$CALLS"
}
# ---------- já atualizado / --force ----------
@test "código já atualizado: nada a fazer, nenhum serviço é tocado" {
    envset SUAP_NODE_ROLE=app
    GIT_PENDING=0 run bash "$W" --yes --no-doctor
    assert_success
    assert_output --partial "já está atualizado"
    ! grep -q 'supervisorctl' "$CALLS"
    ! grep -q 'm pip install' "$CALLS"
    ! grep -q 'manage.py' "$CALLS"
}
@test "--force executa o fluxo completo mesmo já atualizado" {
    envset SUAP_NODE_ROLE=app
    GIT_PENDING=0 run bash "$W" --yes --no-doctor --force
    assert_success
    grep -qx 'supervisorctl stop suap' "$CALLS"
    grep -q 'm pip install' "$CALLS"
}
@test "--dry-run também avisa que já está atualizado (sem fetch)" {
    envset SUAP_NODE_ROLE=app
    GIT_PENDING=0 run bash "$W" --yes --no-doctor --dry-run
    assert_success
    assert_output --partial "já está atualizado"
    ! grep -q '^git fetch' "$CALLS"
}
@test "com commits pendentes o fluxo segue normalmente" {
    envset SUAP_NODE_ROLE=app
    GIT_PENDING=3 run bash "$W" --yes --no-doctor
    assert_success
    grep -qx 'supervisorctl stop suap' "$CALLS"
}
# ---------- hook pós-código ----------
mkcodehook() {
    CODEHOOK="$TD/codehook.sh"
    printf '#!/bin/bash\necho "codehook new=$SUAP_UPDATE_NEW_COMMIT dir=$(pwd)" >> "$CALLS"\n%s\n' "${1:-exit 0}" > "$CODEHOOK"
    chmod 755 "$CODEHOOK"
    envset "SUAP_UPDATE_POST_CODE_HOOK=$CODEHOOK"
}
@test "hook pós-código roda depois do git pull e das dependências, antes do migrate" {
    mkcodehook
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_MIGRATE=yes
    run bash "$W" --yes --no-doctor
    assert_success
    assert_output --partial "hook pós-código"
    grep -q "codehook new=bbb222 dir=$BASE_DIR/suap" "$CALLS"
    l_pull=$(grep -n '^git pull' "$CALLS" | head -1 | cut -d: -f1)
    l_hook=$(grep -n '^codehook' "$CALLS" | head -1 | cut -d: -f1)
    l_mig=$(grep -n 'manage.py migrate' "$CALLS" | head -1 | cut -d: -f1)
    [ "$l_pull" -lt "$l_hook" ]
    [ "$l_hook" -lt "$l_mig" ]
}
@test "hook pós-código roda em qualquer papel, inclusive celery" {
    mkcodehook
    envset SUAP_NODE_ROLE=celery
    run bash "$W" --yes --no-doctor
    assert_success
    grep -q '^codehook' "$CALLS"
}
@test "falha do hook pós-código com --yes aborta, restaura o código e reinicia" {
    mkcodehook "exit 5"
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor
    assert_failure 1
    grep -q 'git reset -q --hard aaa111' "$CALLS"
    grep -qx 'supervisorctl start suap' "$CALLS"
    ! grep -q 'manage.py' "$CALLS"
}
@test "hook pós-código inválido é recusado antes de parar serviços" {
    mkcodehook
    chmod 777 "$CODEHOOK"
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor
    assert_failure 1
    assert_output --partial "SUAP_UPDATE_POST_CODE_HOOK"
    ! grep -q 'supervisorctl stop' "$CALLS"
}
@test "--no-hooks ignora também o hook pós-código" {
    mkcodehook
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor --no-hooks
    assert_success
    ! grep -q '^codehook' "$CALLS"
}
@test "--dry-run mostra o hook pós-código sem executá-lo" {
    mkcodehook
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor --dry-run
    assert_output --partial "DRY-RUN: hook $CODEHOOK"
    ! grep -q '^codehook' "$CALLS"
}
# ---------- espera os processos antigos terminarem ----------
@test "espera um processo filho antigo terminar antes de atualizar o código" {
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_STOP_TIMEOUT=20
    bash -c 'sleep 3' &
    export STUB_PID_suap=$!
    start=$(date +%s)
    run bash "$W" --yes --no-doctor
    elapsed=$(( $(date +%s) - start ))
    assert_success
    assert_output --partial "Aguardando 1 processo(s)"
    [ "$elapsed" -ge 2 ]
    l_stop=$(grep -n '^supervisorctl stop suap' "$CALLS" | head -1 | cut -d: -f1)
    l_pull=$(grep -n '^git pull' "$CALLS" | head -1 | cut -d: -f1)
    [ "$l_stop" -lt "$l_pull" ]
}
@test "espera também os descendentes (workers órfãos do gunicorn)" {
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_STOP_TIMEOUT=20
    bash -c 'sleep 3 & wait' &
    export STUB_PID_suap=$!
    sleep 0.5
    start=$(date +%s)
    run bash "$W" --yes --no-doctor
    elapsed=$(( $(date +%s) - start ))
    assert_success
    [ "$elapsed" -ge 2 ]
}
@test "tempo esgotado: erro, serviços ficam parados e o código não é alterado" {
    envset SUAP_NODE_ROLE=app SUAP_UPDATE_STOP_TIMEOUT=2
    sleep 30 &
    export STUB_PID_suap=$!
    run bash "$W" --yes --no-doctor
    kill "$STUB_PID_suap" 2> /dev/null || true
    assert_failure 1
    assert_output --partial "Processos ainda ativos após 2s"
    assert_output --partial "O código NÃO foi alterado"
    ! grep -q '^git pull' "$CALLS"
    ! grep -q 'supervisorctl start' "$CALLS"
}
@test "sem processos remanescentes não há espera" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor
    assert_success
    refute_output --partial "Aguardando"
}
@test "--dry-run só informa que aguardaria" {
    envset SUAP_NODE_ROLE=app
    run bash "$W" --yes --no-doctor --dry-run --force
    assert_success
    assert_output --partial "aguardaria os processos terminarem"
}
