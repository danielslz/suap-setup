#!/usr/bin/env bats
# tests/unit/test_adopt.bats - lib/cmd-adopt.sh (adoção de VM existente)
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    unset SUAP_NODE_ROLE SUAP_SETUP_DRY_RUN
    TD="$(mktemp -d)"
    export SUAP_SETUP_ENV_FILE="$TD/.env"
    export SUAP_SETUP_CONFIG_DIR="$TD/config"
    export SUAP_SETUP_STATE_DIR="$TD/state"
    export SUAP_SETUP_NO_SUDO=1
    export SUAP_SUPERVISOR_CONF_DIR="$TD/conf.d"
    BASE="$TD/app"
    mkdir -p "$SUAP_SUPERVISOR_CONF_DIR" "$TD/stubs"
    printf 'BASE_DIR=%s\nSUAP_DIR=%s/suap\nSUAP_NODE_ROLE=app\nSEGREDO=abc123\n' "$BASE" "$BASE" > "$SUAP_SETUP_ENV_FILE"
    printf '#!/bin/sh\necho "supervisorctl $*" >> "%s/calls.log"\n' "$TD" > "$TD/stubs/supervisorctl"
    for c in apt-get dnf pacman uv pip; do
        printf '#!/bin/sh\necho "%s $*" >> "%s/calls.log"\n' "$c" "$TD" > "$TD/stubs/$c"
    done
    chmod +x "$TD"/stubs/*
    export PATH="$TD/stubs:$PATH"
    CMD="${PROJECT_ROOT}/lib/cmd-adopt.sh"
}
teardown() { rm -rf "$TD"; }
@test "--help sai 0 e lista as opções" {
    run bash "$CMD" --help
    assert_success
    assert_output --partial "--dry-run"
    assert_output --partial "--no-doctor"
}
@test "opção desconhecida sai 1" {
    run bash "$CMD" --xpto
    assert_failure 1
}
@test "sem papel: erro" {
    printf 'BASE_DIR=%s\n' "$BASE" > "$SUAP_SETUP_ENV_FILE"
    run bash "$CMD" --yes --no-doctor
    assert_failure 1
    assert_output --partial "Papel não definido"
}
@test "papel nginx não usa supervisor" {
    run bash "$CMD" --role nginx --yes --no-doctor
    assert_failure 1
    assert_output --partial "doctor"
}
@test "instala somente os arquivos do papel app" {
    run bash "$CMD" --yes --no-doctor
    assert_success
    [ -f "$SUAP_SUPERVISOR_CONF_DIR/suap.conf" ]
    [ ! -f "$SUAP_SUPERVISOR_CONF_DIR/celery_worker.conf" ]
    [ -x "$BASE/scripts/run_suap.sh" ]
    [ ! -f "$BASE/scripts/run_celery_worker.sh" ]
    grep -q "command = $BASE/scripts/run_suap.sh" "$SUAP_SUPERVISOR_CONF_DIR/suap.conf"
    grep -q "directory = $BASE/suap/" "$SUAP_SUPERVISOR_CONF_DIR/suap.conf"
    grep -q 'SEGREDO=abc123' "$BASE/.env"
    [ "$(stat -c %a "$BASE/.env")" = "600" ]
    grep -q "supervisorctl reread" "$TD/calls.log"
    grep -q "supervisorctl update" "$TD/calls.log"
}
@test "papel celery instala os 3 programas celery" {
    run bash "$CMD" --role celery --yes --no-doctor
    assert_success
    for p in celery_worker celery_beat celery_flower; do
        [ -f "$SUAP_SUPERVISOR_CONF_DIR/$p.conf" ]
        [ -x "$BASE/scripts/run_$p.sh" ]
    done
    [ ! -f "$SUAP_SUPERVISOR_CONF_DIR/suap.conf" ]
}
@test "segunda execução não altera nada nem cria backup" {
    run bash "$CMD" --yes --no-doctor
    assert_success
    rm -f "$TD/calls.log"
    run bash "$CMD" --yes --no-doctor
    assert_success
    assert_output --partial "já está igual"
    [ ! -f "$TD/calls.log" ]
    [ ! -d "$SUAP_SETUP_STATE_DIR/adopt-backups" ]
}
@test "arquivo diferente é salvo em adopt-backups antes de substituir" {
    echo "conf manual" > "$SUAP_SUPERVISOR_CONF_DIR/suap.conf"
    run bash "$CMD" --yes --no-doctor
    assert_success
    local b
    b="$(ls -d "$SUAP_SETUP_STATE_DIR"/adopt-backups/*)"
    [ "$(cat "$b/suap.conf")" = "conf manual" ]
    assert_output --partial "adopt-backups"
    grep -q "command = $BASE/scripts/run_suap.sh" "$SUAP_SUPERVISOR_CONF_DIR/suap.conf"
}
@test "--dry-run não altera nada" {
    echo "conf manual" > "$SUAP_SUPERVISOR_CONF_DIR/suap.conf"
    run bash "$CMD" --dry-run --no-doctor
    assert_success
    assert_output --partial "DRY-RUN"
    [ "$(cat "$SUAP_SUPERVISOR_CONF_DIR/suap.conf")" = "conf manual" ]
    [ ! -e "$BASE" ]
    [ ! -d "$SUAP_SETUP_STATE_DIR/adopt-backups" ]
    [ ! -f "$TD/calls.log" ]
}
@test "não instala pacotes nem toca em SUAP_DIR e venv" {
    mkdir -p "$BASE/suap" "$BASE/venv"
    echo x > "$BASE/suap/arquivo"
    run bash "$CMD" --yes --no-doctor
    assert_success
    ! grep -Eq "apt-get|dnf|pacman|uv |pip " "$TD/calls.log"
    [ "$(cat "$BASE/suap/arquivo")" = "x" ]
    [ -z "$(ls -A "$BASE/venv")" ]
}
@test "doctor roda antes e depois por padrão" {
    run bash "$CMD" --yes
    assert_success
    assert_output --partial "doctor (antes)"
    assert_output --partial "doctor (depois)"
}
@test "papel inválido sai 1 e não altera nada" {
    run bash "$CMD" --role banco --yes --no-doctor
    assert_failure 1
    assert_output --partial "Papel inválido"
    [ -z "$(ls "$SUAP_SUPERVISOR_CONF_DIR")" ]
}
@test ".env inexistente sai 1 orientando o configure" {
    SUAP_SETUP_ENV_FILE="$TD/nao-existe.env" run bash "$CMD" --role app --yes --no-doctor
    assert_failure 1
    assert_output --partial "configure"
}
@test "sem root, reexecuta com sudo preservando os argumentos" {
    [ "$EUID" -ne 0 ] || skip "executando como root"
    unset SUAP_SETUP_NO_SUDO
    printf '#!/bin/sh\necho "sudo $*" >> "%s/calls.log"\n' "$TD" > "$TD/stubs/sudo"; chmod +x "$TD/stubs/sudo"
    run bash "$CMD" --role app --yes --no-doctor
    assert_success
    assert_output --partial "Elevando permissões"
    grep -qx "sudo bash $CMD --role app --yes --no-doctor" "$TD/calls.log"
    [ -z "$(ls "$SUAP_SUPERVISOR_CONF_DIR")" ]
}
@test "papel nginx não usa Supervisor e orienta o doctor" {
    run bash "$CMD" --role nginx --yes --no-doctor
    assert_failure 1
    assert_output --partial "doctor"
}
@test "--only adota só o programa indicado e mantém os demais" {
    printf 'SUAP_NODE_ROLE=celery\nBASE_DIR=%s\nSUAP_DIR=%s/suap\n' "$BASE" "$BASE" > "$SUAP_SETUP_ENV_FILE"
    run bash "$CMD" --role celery --only celery_worker --no-env --yes --no-doctor
    assert_success
    [ -f "$SUAP_SUPERVISOR_CONF_DIR/celery_worker.conf" ]
    [ -x "$BASE/scripts/run_celery_worker.sh" ]
    [ ! -f "$SUAP_SUPERVISOR_CONF_DIR/celery_beat.conf" ]
    [ ! -f "$BASE/scripts/run_celery_beat.sh" ]
    [ ! -f "$BASE/scripts/run_celery_flower.sh" ]
    assert_output --partial "celery_beat: fora de --only"
}
@test "--no-env não copia o .env para BASE_DIR" {
    run bash "$CMD" --role app --no-env --yes --no-doctor
    assert_success
    [ ! -f "$BASE/.env" ]
    assert_output --partial "--no-env"
}
@test "sem --no-env o .env é copiado e protegido (600, ou 640 se o dono foi ajustado)" {
    run bash "$CMD" --role app --yes --no-doctor
    assert_success
    [[ "$(stat -c %a "$BASE/.env")" =~ ^(600|640)$ ]]
}
@test ".env dos runners fica root:grupo-do-usuário-do-Supervisor, modo 640" {
    printf '#!/bin/bash\nif [[ "$*" == *www-data* ]]; then case "$1" in -gn) echo wwwgrp ;; esac; exit 0; fi\nexec /usr/bin/id "$@"\n' > "$TD/stubs/id"
    printf '#!/bin/sh\necho "chown $*" >> "%s/calls.log"\n' "$TD" > "$TD/stubs/chown"
    chmod +x "$TD/stubs/id" "$TD/stubs/chown"
    run bash "$CMD" --role app --yes --no-doctor
    assert_success
    grep -qx "chown root:wwwgrp $BASE/.env" "$TD/calls.log"
    [ "$(stat -c %a "$BASE/.env")" = "640" ]
}
@test "chown do .env falha: avisa que os runners podem não conseguir ler" {
    printf '#!/bin/bash\nif [[ "$*" == *www-data* ]]; then case "$1" in -gn) echo wwwgrp ;; esac; exit 0; fi\nexec /usr/bin/id "$@"\n' > "$TD/stubs/id"
    printf '#!/bin/sh\nexit 1\n' > "$TD/stubs/chown"; chmod +x "$TD/stubs/id" "$TD/stubs/chown"
    run bash "$CMD" --role app --yes --no-doctor
    assert_success
    assert_output --partial "podem não conseguir lê-lo"
    [ "$(stat -c %a "$BASE/.env")" = "600" ]
}
@test "--only com programa fora do papel sai 1 sem alterar nada" {
    run bash "$CMD" --role app --only celery_beat --yes --no-doctor
    assert_failure 1
    assert_output --partial "não pertence ao papel app"
    [ -z "$(ls "$SUAP_SUPERVISOR_CONF_DIR")" ]
}
@test "--only sem valor sai 1" {
    run bash "$CMD" --role app --only
    assert_failure 1
    assert_output --partial "--only exige"
}
@test "--dry-run roda o doctor só uma vez" {
    run bash "$CMD" --role app --dry-run
    assert_output --partial "doctor (antes)"
    refute_output --partial "doctor (depois)"
}
@test "sem --dry-run o doctor roda antes e depois" {
    run bash "$CMD" --role app --yes
    assert_output --partial "doctor (antes)"
    assert_output --partial "doctor (depois)"
}
