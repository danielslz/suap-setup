#!/usr/bin/env bats
# tests/unit/test_celery_runner.bats - supervisor/run_celery_worker.sh monta a linha do celery
setup() {
    load '../test_helper/common-setup'
    TD="$(mktemp -d)"
    mkdir -p "$TD/scripts" "$TD/suap" "$TD/venv/bin"
    cp "${PROJECT_ROOT}/supervisor/run_celery_worker.sh" "$TD/scripts/"
    printf '#!/bin/bash\necho "celery $*"\n' > "$TD/venv/bin/celery"; chmod +x "$TD/venv/bin/celery"
}
teardown() { rm -rf "$TD"; }
@test "sem variáveis opcionais: linha idêntica à anterior" {
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    assert_output --partial "celery -A suap worker --autoscale=5,2 -l INFO -Q geral,celery_beat"
    refute_output --partial "max-memory"
}
@test "limites por filho e argumentos extras entram na linha" {
    printf 'CELERY_MAX_MEMORY_PER_CHILD=1500000\nCELERY_MAX_TASKS_PER_CHILD=100\nCELERY_EXTRA_ARGS=--events --pool=prefork\nCELERY_QUEUE=geral,fila_exemplo\n' > "$TD/.env"
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    assert_output --partial "-Q geral,fila_exemplo --max-memory-per-child=1500000 --max-tasks-per-child=100 --events --pool=prefork"
}
