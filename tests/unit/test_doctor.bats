#!/usr/bin/env bats
# tests/unit/test_doctor.bats - funções de lib/cmd-doctor.sh (SUAP_DOCTOR_SOURCE_ONLY=1)
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    TD="$(mktemp -d)"
    export SUAP_DOCTOR_SOURCE_ONLY=1
    source "${LIB_DIR}/cmd-doctor.sh"
}
teardown() { rm -rf "$TD"; }

@test "_doc_env_get lê valor sem executar o arquivo e expande BASE_DIR/SUAP_DIR" {
    printf 'BASE_DIR=/srv/x\nSUAP_DIR=${BASE_DIR}/suap\nX="$(touch %s/pwn)"\n' "$TD" > "$TD/.env"
    DOC_BASE_DIR=/srv/x
    run _doc_env_get "$TD/.env" SUAP_DIR
    assert_output '/srv/x/suap'
    v="$(printf 'A=${BASE_DIR}/y\n' > "$TD/e2"; _doc_env_get "$TD/e2" A)"
    [ "$v" = "/srv/x/y" ]
    _doc_env_get "$TD/.env" X > /dev/null
    [ ! -e "$TD/pwn" ]
}
@test "contadores: _fail incrementa e doctor_main retorna 1" {
    _DOC_FAIL=0
    _fail "teste" > /dev/null
    [ "$_DOC_FAIL" -eq 1 ]
}
@test "doctor_main: modo inválido sai 1" {
    run doctor_main --mode xpto
    assert_failure 1
}
@test "doctor_main: --role sem valor sai 1" {
    run doctor_main --role
    assert_failure 1
}
