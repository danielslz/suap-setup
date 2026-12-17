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
    assert_output --partial "celery -A suap worker --autoscale=5,2 -l INFO -Q geral,beat"
    refute_output --partial "max-memory"
}
@test "limites por filho e argumentos extras entram na linha" {
    printf 'CELERY_MAX_MEMORY_PER_CHILD=1500000\nCELERY_MAX_TASKS_PER_CHILD=100\nCELERY_EXTRA_ARGS=--events --pool=prefork\nCELERY_QUEUE=geral,fila_exemplo\n' > "$TD/.env"
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    assert_output --partial "-Q geral,fila_exemplo --max-memory-per-child=1500000 --max-tasks-per-child=100 --events --pool=prefork"
}
@test "env_expand: valor com ; $() e crases NÃO executa nada" {
    printf 'CELERY_FLOWER_AUTH=op:a;touch %s/PWNED;b$(touch %s/PWNED2)`touch %s/PWNED3`\nCELERY_QUEUE=geral,beat\n' "$TD" "$TD" "$TD" > "$TD/.env"
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    [ ! -e "$TD/PWNED" ]
    [ ! -e "$TD/PWNED2" ]
    [ ! -e "$TD/PWNED3" ]
}
@test "env_expand: expande \${VAR} de linhas anteriores e preserva senha com $ & e espaços" {
    cat > "$TD/.env" <<'IN'
BASE=/srv/x
CELERY_QUEUE=${BASE}/fila
CELERY_EXTRA_ARGS=--hostname=a&b$c
IN
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    assert_output --partial "-Q /srv/x/fila"
    assert_output --partial "--hostname=a&b$c"
}
@test "env_expand: aspas simples são literais; aspas duplas são removidas" {
    cat > "$TD/.env" <<'IN'
CELERY_QUEUE='${NAO_EXPANDE}'
CELERY_EXTRA_ARGS="--events"
IN
    run bash "$TD/scripts/run_celery_worker.sh"
    assert_success
    assert_output --partial '-Q ${NAO_EXPANDE}'
    assert_output --partial "--events"
}
@test "runners do celery exportam VIRTUAL_ENV e colocam o venv no PATH" {
    local r
    for r in worker beat flower; do
        cp "${PROJECT_ROOT}/supervisor/run_celery_${r}.sh" "$TD/scripts/"
        printf '#!/bin/bash\necho "celery VIRTUAL_ENV=${VIRTUAL_ENV:-} PATH=${PATH%%%%:*}"\n' > "$TD/venv/bin/celery"
        chmod +x "$TD/venv/bin/celery"
        run bash "$TD/scripts/run_celery_${r}.sh"
        assert_success
        assert_output --partial "VIRTUAL_ENV=$TD/venv PATH=$TD/venv/bin"
    done
}
