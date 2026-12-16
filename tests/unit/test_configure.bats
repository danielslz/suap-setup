#!/usr/bin/env bats
# tests/unit/test_configure.bats - lib/cmd-configure.sh (assistente do .env da VM)
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    TD="$(mktemp -d)"
    export SUAP_SETUP_ENV_FILE="$TD/.env"
    export SUAP_SETUP_CONFIG_DIR="$TD/config"
    export SUAP_SETUP_STATE_DIR="$TD/state"
    export SUAP_DETECT_ROOT="${PROJECT_ROOT}/tests/fixtures/vm"
    CMD="${PROJECT_ROOT}/lib/cmd-configure.sh"
}
teardown() { rm -rf "$TD"; }

@test "--help sai 0 e lista as opções" {
    run bash "$CMD" --help
    assert_success
    assert_output --partial "--detect"
    assert_output --partial "--dry-run"
}

@test "opção desconhecida sai 1" {
    run bash "$CMD" --xpto
    assert_failure 1
}

@test "papel inválido sai 1" {
    run bash "$CMD" --role xpto --yes
    assert_failure 1
}

@test "--detect --yes preenche a partir do rootfs falso sem perguntar" {
    run bash "$CMD" --detect --yes < /dev/null
    assert_success
    grep -q '^SUAP_NODE_MODE=native$' "$TD/.env"
    grep -q '^SUAP_NODE_ROLE=app+celery$' "$TD/.env"
    grep -q '^BASE_DIR=/srv/app$' "$TD/.env"
    grep -q '^SUAP_DIR=/srv/app/suap$' "$TD/.env"
    grep -q '^GUNICORN_WORKERS=7$' "$TD/.env"
    grep -q '^GUNICORN_THREADS=2$' "$TD/.env"
    grep -q '^SUAP_PYTHON_PKG=pip$' "$TD/.env"
    grep -q '^SUAP_UPDATE_MIGRATE=yes$' "$TD/.env"
    grep -q '^SUAP_UPDATE_SYNC_PERMISSIONS=no$' "$TD/.env"
    [ "$(stat -c '%a' "$TD/.env")" = "600" ]
}

@test "segredos detectados são gravados mas nunca aparecem na saída" {
    run bash "$CMD" --detect --yes < /dev/null
    assert_success
    grep -q 'SenhaFicticia123' "$TD/.env"
    grep -q 'SenhaFlower456' "$TD/.env"
    refute_output --partial "SenhaFicticia123"
    refute_output --partial "SenhaFlower456"
}

@test "--dry-run não grava nada e mascara segredos" {
    run bash "$CMD" --detect --yes --dry-run < /dev/null
    assert_success
    [ ! -e "$TD/.env" ]
    assert_output --partial "SUAP_NODE_ROLE=app+celery"
    refute_output --partial "SenhaFicticia123"
    refute_output --partial "SenhaFlower456"
}

@test "re-execução é idempotente (sem novo backup nem alteração)" {
    run bash "$CMD" --detect --yes < /dev/null
    assert_success
    cp "$TD/.env" "$TD/antes"
    run bash "$CMD" --detect --yes < /dev/null
    assert_success
    cmp "$TD/.env" "$TD/antes"
    run bash -c "ls '$TD'/.env.bak-* 2>/dev/null | wc -l"
    assert_output "0"
}

@test "linhas desconhecidas e comentários do .env são preservados" {
    printf '# meu comentário\nOUTRA_VAR=valor com espaço\nSUAP_NODE_ROLE=app\n' > "$TD/.env"
    run bash "$CMD" --yes --mode native < /dev/null
    assert_success
    grep -q '^# meu comentário$' "$TD/.env"
    grep -q '^OUTRA_VAR=valor com espaço$' "$TD/.env"
    grep -q '^SUAP_NODE_ROLE=app$' "$TD/.env"
    ls "$TD"/.env.bak-* > /dev/null
}

@test "valor atual do .env tem prioridade sobre o detectado" {
    printf 'GUNICORN_WORKERS=3\n' > "$TD/.env"
    run bash "$CMD" --detect --yes < /dev/null
    assert_success
    grep -q '^GUNICORN_WORKERS=3$' "$TD/.env"
}

@test "modo interativo: respostas via stdin; uv só se digitado" {
    # modo, papel, BASE_DIR, SUAP_DIR, VENV_DIR, URL, branch, workers, threads, pkg, 3 update
    run bash "$CMD" --env-file "$TD/x.env" <<'EOF'
native
app
/srv/x
/srv/x/suap
/srv/x/venv
https://gitlab.exemplo.com/org/suap.git
main
/root/.ssh/id_suap
4
2
uv
yes
no
yes
EOF
    assert_success
    grep -q '^SUAP_NODE_ROLE=app$' "$TD/x.env"
    grep -q '^BASE_DIR=/srv/x$' "$TD/x.env"
    grep -q '^SUAP_GIT_SSH_KEY=/root/.ssh/id_suap$' "$TD/x.env"
    grep -q '^SUAP_GIT_BRANCH=main$' "$TD/x.env"
    grep -q '^SUAP_PYTHON_PKG=uv$' "$TD/x.env"
    grep -q '^SUAP_UPDATE_COLLECTSTATIC=no$' "$TD/x.env"
    grep -q '^SUAP_UPDATE_SYNC_PERMISSIONS=yes$' "$TD/x.env"
}

@test "padrão do gerenciador é pip quando nada é detectado" {
    run bash "$CMD" --yes --role app --env-file "$TD/y.env" < /dev/null
    assert_success
    grep -q '^SUAP_PYTHON_PKG=pip$' "$TD/y.env"
}

@test "papel nginx grava só modo e papel" {
    run bash "$CMD" --yes --role nginx --env-file "$TD/n.env" < /dev/null
    assert_success
    grep -q '^SUAP_NODE_ROLE=nginx$' "$TD/n.env"
    ! grep -q '^BASE_DIR=' "$TD/n.env"
}

@test "modo docker não exige papel" {
    run bash "$CMD" --yes --mode docker --env-file "$TD/d.env" < /dev/null
    assert_success
    grep -q '^SUAP_NODE_MODE=docker$' "$TD/d.env"
}

@test "--yes sem papel nem detecção falha com mensagem" {
    run bash "$CMD" --yes --env-file "$TD/z.env" < /dev/null
    assert_failure 1
    [ ! -e "$TD/z.env" ]
}

@test "dispatcher: configure aponta para lib/cmd-configure.sh" {
    SUAP_SETUP_DRY_RUN=1 run "${PROJECT_ROOT}/bin/suap-setup" configure --dry-run
    assert_success
    assert_output --partial "cmd-configure.sh"
}
@test "interativo: modo inválido sai 1 sem gravar" {
    run bash "$CMD" --env-file "$TD/x.env" <<'IN'
cloud
IN
    assert_failure 1
    assert_output --partial "Modo inválido"
    [ ! -f "$TD/x.env" ]
}
@test "interativo: gerenciador de pacotes inválido sai 1 sem gravar" {
    run bash "$CMD" --env-file "$TD/x.env" <<'IN'
native
app
/srv/x
/srv/x/suap
/srv/x/venv
https://gitlab.exemplo.com/org/suap.git
main

4
2
banana
IN
    assert_failure 1
    assert_output --partial "Gerenciador inválido: banana"
    [ ! -f "$TD/x.env" ]
}
@test "interativo: resposta inválida em pergunta sim/não sai 1 sem gravar" {
    run bash "$CMD" --env-file "$TD/x.env" <<'IN'
native
app
/srv/x
/srv/x/suap
/srv/x/venv
https://gitlab.exemplo.com/org/suap.git
main

4
2
pip
talvez
IN
    assert_failure 1
    assert_output --partial "Valor inválido"
    [ ! -f "$TD/x.env" ]
}
@test "interativo: Enter aceita os padrões exibidos" {
    run bash "$CMD" --env-file "$TD/x.env" --role app --mode native <<'IN'
IN
    assert_success
    grep -q '^SUAP_NODE_ROLE=app$' "$TD/x.env"
    grep -q '^SUAP_NODE_MODE=native$' "$TD/x.env"
}
