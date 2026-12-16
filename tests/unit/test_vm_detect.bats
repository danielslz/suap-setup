#!/usr/bin/env bats
# tests/unit/test_vm_detect.bats - lib/vm-detect.sh contra rootfs fictício
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    source "${COMMON_SH}"
    source "${LIB_DIR}/vm-common.sh"
    source "${LIB_DIR}/vm-detect.sh"
    export SUAP_DETECT_ROOT="${PROJECT_ROOT}/tests/fixtures/vm"
}
_val() { awk -F'\t' -v k="$1" '$1==k{print $2; exit}'; }

@test "supervisor: papel app+celery, BASE_DIR e SUAP_DIR" {
    out="$(vm_detect_supervisor)"
    [ "$(echo "$out" | _val SUAP_NODE_ROLE)" = "app+celery" ]
    [ "$(echo "$out" | _val BASE_DIR)" = "/srv/app" ]
    [ "$(echo "$out" | _val SUAP_DIR)" = "/srv/app/suap" ]
}
@test "runners: workers, threads, autoscale e fila" {
    out="$(vm_detect_runners /srv/app)"
    [ "$(echo "$out" | _val GUNICORN_WORKERS)" = "7" ]
    [ "$(echo "$out" | _val GUNICORN_THREADS)" = "2" ]
    [ "$(echo "$out" | _val CELERY_MAX_WORKERS)" = "8" ]
    [ "$(echo "$out" | _val CELERY_MIN_WORKERS)" = "3" ]
    [ "$(echo "$out" | _val CELERY_QUEUE)" = "geral,filaexemplo" ]
}
@test "runners: segredos marcados com secret=1" {
    out="$(vm_detect_runners /srv/app)"
    echo "$out" | awk -F'\t' '$1=="CELERY_FLOWER_AUTH"{exit $4==1?0:1}'
    echo "$out" | awk -F'\t' '$1=="CELERY_BROKER_URL"{exit $4==1?0:1}'
}
@test "vm_detect_print não vaza segredos" {
    run bash -c 'source "$1"; source "$2"; source "$3"; SUAP_DETECT_ROOT="$4" vm_detect_all | vm_detect_print' _ "${COMMON_SH}" "${LIB_DIR}/vm-common.sh" "${LIB_DIR}/vm-detect.sh" "${SUAP_DETECT_ROOT}"
    assert_success
    assert_output --partial "GUNICORN_WORKERS"
    refute_output --partial "SenhaFicticia123"
    refute_output --partial "SenhaFlower456"
    refute_output --partial "SenhaRedisFicticia789"
}
@test "nginx: upstreams, server_name e static" {
    out="$(vm_detect_nginx)"
    echo "$out" | grep -q $'NGINX_UPSTREAM\t10.0.0.11:8000'
    echo "$out" | grep -q $'NGINX_UPSTREAM\t10.0.0.12:8000'
    [ "$(echo "$out" | _val NGINX_SERVER_NAME)" = "suap.exemplo.invalid" ]
    echo "$out" | grep -q $'NGINX_STATIC_PATH\t/srv/app/suap/static/'
}
@test "redis: bind, porta e senha (secreta)" {
    out="$(vm_detect_redis)"
    [ "$(echo "$out" | _val REDIS_BIND)" = "10.0.0.5 127.0.0.1" ]
    [ "$(echo "$out" | _val REDIS_PORT)" = "6380" ]
    echo "$out" | awk -F'\t' '$1=="REDIS_PASSWORD"{exit $4==1?0:1}'
}
@test "systemd: detecta unidade gunicorn" {
    run vm_detect_systemd
    assert_output --partial "gunicorn-suap.service"
}
@test "detecção não grava nada no rootfs" {
    before="$(find "${SUAP_DETECT_ROOT}" -type f -exec cksum {} + | sort)"
    vm_detect_all > /dev/null
    after="$(find "${SUAP_DETECT_ROOT}" -type f -exec cksum {} + | sort)"
    [ "$before" = "$after" ]
}
@test "rootfs vazio não gera saída nem erro" {
    SUAP_DETECT_ROOT="$(mktemp -d)" run vm_detect_all
    assert_success
    assert_output ""
}
@test "runners legados: fila no padrão de CELERY_QUEUE, limites por filho e venv do activate" {
    out="$(vm_detect_runners /srv/legacy)"
    [ "$(echo "$out" | _val CELERY_QUEUE)" = "geral,fila_exemplo" ]
    [ "$(echo "$out" | _val CELERY_MAX_MEMORY_PER_CHILD)" = "1500000" ]
    [ "$(echo "$out" | _val CELERY_MAX_TASKS_PER_CHILD)" = "100" ]
    [ "$(echo "$out" | _val VENV_DIR)" = "/srv/legacy/env" ]
    [ "$(echo "$out" | _val CELERY_MAX_WORKERS)" = "4" ]
}
@test "runners: linhas comentadas não contam como limites" {
    out="$(vm_detect_runners /srv/app)"
    [ -z "$(echo "$out" | _val CELERY_MAX_MEMORY_PER_CHILD)" ]
}
@test "runner legado do Flower: broker e senha nos padrões VAR=${VAR:-valor} (segredos)" {
    out="$(vm_detect_runners /srv/legacy)"
    [ "$(echo "$out" | _val CELERY_BROKER_URL)" = "redis://:SenhaRedisFicticia@192.0.2.10:6379/3" ]
    [ "$(echo "$out" | _val CELERY_FLOWER_AUTH)" = "operador:SenhaFlowerFicticia" ]
    echo "$out" | awk -F'\t' '$1=="CELERY_FLOWER_AUTH"{exit $4==1?0:1}'
    echo "$out" | awk -F'\t' '$1=="CELERY_BROKER_URL"{exit $4==1?0:1}'
}
@test "vm_detect_print não vaza a senha do Flower detectada pelo padrão" {
    out="$(vm_detect_runners /srv/legacy | vm_detect_print)"
    [[ "$out" != *SenhaFlowerFicticia* ]]
    [[ "$out" != *SenhaRedisFicticia* ]]
}
@test "runner legado do gunicorn: workers e threads com comentário no fim da linha" {
    out="$(vm_detect_runners /srv/legacy)"
    [ "$(echo "$out" | _val GUNICORN_WORKERS)" = "17" ]
    [ "$(echo "$out" | _val GUNICORN_THREADS)" = "2" ]
}
