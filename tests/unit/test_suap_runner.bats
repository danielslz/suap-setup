#!/usr/bin/env bats
# tests/unit/test_suap_runner.bats - supervisor/run_suap.sh (locale do sistema, .env e linha do gunicorn)
setup() {
    load '../test_helper/common-setup'
    TD="$(mktemp -d)"
    mkdir -p "$TD/scripts" "$TD/suap" "$TD/venv/bin" "$TD/logs"
    cp "${PROJECT_ROOT}/supervisor/run_suap.sh" "$TD/scripts/"
    printf '#!/bin/bash\necho "gunicorn $* LANG=${LANG:-} LC_ALL=${LC_ALL:-} VIRTUAL_ENV=${VIRTUAL_ENV:-} PATH=${PATH%%:*}"\n' > "$TD/venv/bin/gunicorn"
    chmod +x "$TD/venv/bin/gunicorn"
    unset LANG LC_ALL
}
teardown() { rm -rf "$TD"; }
@test "usa GUNICORN_WORKERS e GUNICORN_THREADS do .env" {
    printf 'GUNICORN_WORKERS=17\nGUNICORN_THREADS=2\n' > "$TD/.env"
    run bash "$TD/scripts/run_suap.sh"
    assert_success
    assert_output --partial "-w 17 --threads 2 -b :8000"
    assert_output --partial "--timeout=600"
}
@test "locale do sistema é lido sem executar o arquivo" {
    printf 'LANG=pt_BR.UTF-8\nLC_ALL="pt_BR.UTF-8"\nX=$(touch %s/PWNED)\n' "$TD" > "$TD/locale"
    SUAP_LOCALE_FILE="$TD/locale" run bash "$TD/scripts/run_suap.sh"
    assert_success
    assert_output --partial "LANG=pt_BR.UTF-8 LC_ALL=pt_BR.UTF-8"
    [ ! -e "$TD/PWNED" ]
}
@test "o .env pode sobrescrever o locale do sistema" {
    printf 'LANG=pt_BR.UTF-8\n' > "$TD/locale"
    printf 'LANG=en_US.UTF-8\n' > "$TD/.env"
    SUAP_LOCALE_FILE="$TD/locale" run bash "$TD/scripts/run_suap.sh"
    assert_success
    assert_output --partial "LANG=en_US.UTF-8"
}
@test "sem arquivo de locale legível o runner funciona normalmente" {
    SUAP_LOCALE_FILE="$TD/nao-existe" run bash "$TD/scripts/run_suap.sh"
    assert_success
    assert_output --partial "-w 5 --threads 1"
}
@test "equivale ao activate: VIRTUAL_ENV e PATH do venv (barra final ignorada)" {
    printf 'VENV_DIR=%s/venv/\n' "$TD" > "$TD/.env"
    run bash "$TD/scripts/run_suap.sh"
    assert_success
    assert_output --partial "VIRTUAL_ENV=$TD/venv PATH=$TD/venv/bin"
}
