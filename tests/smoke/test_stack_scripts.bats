#!/usr/bin/env bats
# tests/smoke/test_stack_scripts.bats - scripts de stacks Docker (redis, postgres, arcane, haproxy, minio,
# install-docker) com `docker` falso no PATH; nada é executado de verdade.
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    TD="$(mktemp -d)"
    mkdir -p "$TD/stubs"
    export CALLS="$TD/calls.log"; : > "$CALLS"
    cat > "$TD/stubs/docker" <<'S'
#!/bin/bash
echo "docker $*" >> "$CALLS"
case "$1" in
  ps) [ -z "${STUB_PS:-}" ] || echo "$STUB_PS" ;;
  inspect) exit 1 ;;
  volume|image) exit 1 ;;
esac
exit 0
S
    printf '#!/bin/bash\necho "sudo $*" >> "$CALLS"\n' > "$TD/stubs/sudo"
    chmod +x "$TD/stubs"/*
    export PATH="$TD/stubs:$PATH"
    export DOCKER_STACKS_DIR="$TD/stacks"
    export SUAP_SETUP_ENV_FILE="$TD/.env"
    : > "$SUAP_SETUP_ENV_FILE"
    export SUAP_SETUP_STATE_DIR="$TD/state"
}
teardown() { rm -rf "$TD"; }
# ---------- scripts de stack: existência, sintaxe e delegação ----------
@test "todos os scripts de stack existem e são bash válido" {
    local f
    for f in redis-setup redis-revert postgres-setup postgres-revert arcane-setup arcane-revert \
        arcane-agent-setup arcane-agent-revert haproxy-setup haproxy-revert minio-setup minio-revert \
        install-docker install-docker-revert; do
        [ -f "${PROJECT_ROOT}/docker/${f}.sh" ]
        run bash -n "${PROJECT_ROOT}/docker/${f}.sh"
        assert_success
    done
}
@test "scripts de setup usam lib/common.sh e verificam o Docker" {
    local f
    for f in redis-setup postgres-setup arcane-setup arcane-agent-setup minio-setup; do
        grep -q 'lib/common.sh' "${PROJECT_ROOT}/docker/${f}.sh"
        grep -q 'check_docker_available' "${PROJECT_ROOT}/docker/${f}.sh"
    done
}
@test "scripts de revert de stack usam stack_revert com o nome do stack" {
    grep -q 'stack_revert "redis"' "${PROJECT_ROOT}/docker/redis-revert.sh"
    grep -q 'stack_revert "postgres"' "${PROJECT_ROOT}/docker/postgres-revert.sh"
    grep -q 'stack_revert "arcane"' "${PROJECT_ROOT}/docker/arcane-revert.sh"
    grep -q 'stack_revert "haproxy"' "${PROJECT_ROOT}/docker/haproxy-revert.sh"
}
# ---------- redis-setup ----------
@test "redis-setup: grava compose e .env (modo 600), sobe o stack e confirma o container" {
    STUB_PS=suap-redis REDIS_DOCKER_PASSWORD=SenhaFicticia REDIS_DOCKER_PORT=6390 \
        run bash "${PROJECT_ROOT}/docker/redis-setup.sh"
    assert_success
    assert_output --partial "Redis em execução"
    [ -f "$DOCKER_STACKS_DIR/redis/compose.yaml" ]
    grep -q 'container_name: suap-redis' "$DOCKER_STACKS_DIR/redis/compose.yaml"
    grep -q "^REDIS_DOCKER_PORT='6390'$" "$DOCKER_STACKS_DIR/redis/.env"
    [ "$(stat -c %a "$DOCKER_STACKS_DIR/redis/.env")" = "600" ]
    grep -q 'compose --project-name suap-redis' "$CALLS"
    grep -q ' up -d --remove-orphans' "$CALLS"
}
@test "redis-setup: container não sobe gera erro e sai 1" {
    STUB_PS="" REDIS_DOCKER_PASSWORD=SenhaFicticia run bash "${PROJECT_ROOT}/docker/redis-setup.sh"
    assert_failure 1
    assert_output --partial "Container não está em execução"
}
@test "redis-setup: reexecução reaproveita a senha do .env do stack" {
    STUB_PS=suap-redis REDIS_DOCKER_PASSWORD=SenhaFicticia run bash "${PROJECT_ROOT}/docker/redis-setup.sh"
    assert_success
    STUB_PS=suap-redis run bash "${PROJECT_ROOT}/docker/redis-setup.sh" < /dev/null
    assert_success
    grep -q "^REDIS_DOCKER_PASSWORD='SenhaFicticia'$" "$DOCKER_STACKS_DIR/redis/.env"
}
@test "redis-setup: senha com aspas simples é recusada" {
    STUB_PS=suap-redis REDIS_DOCKER_PASSWORD="se'nha" run bash "${PROJECT_ROOT}/docker/redis-setup.sh"
    assert_failure
    assert_output --partial "aspas simples"
}
# ---------- postgres-setup ----------
@test "postgres-setup: grava compose e .env e sobe o stack" {
    STUB_PS=suap-postgres POSTGRES_DOCKER_DB=suapdb POSTGRES_DOCKER_USER=suap_user \
        POSTGRES_DOCKER_PASSWORD=SenhaFicticia POSTGRES_DOCKER_PORT=5440 \
        run bash "${PROJECT_ROOT}/docker/postgres-setup.sh"
    assert_success
    [ -f "$DOCKER_STACKS_DIR/postgres/compose.yaml" ]
    grep -q "^POSTGRES_DOCKER_DB='suapdb'$" "$DOCKER_STACKS_DIR/postgres/.env"
    grep -q "^POSTGRES_DOCKER_PORT='5440'$" "$DOCKER_STACKS_DIR/postgres/.env"
    grep -q 'compose --project-name suap-postgres' "$CALLS"
}
# ---------- minio-setup ----------
@test "minio-setup: sem SUAP_MINIO_GIT_URL no .env sai 1 orientando o setup" {
    STUB_PS="" run bash "${PROJECT_ROOT}/docker/minio-setup.sh"
    assert_failure 1
    assert_output --partial "SUAP_MINIO_GIT_URL"
}
# ---------- revert (dry-run) ----------
@test "redis-revert --dry-run: mostra o compose down e não executa" {
    mkdir -p "$DOCKER_STACKS_DIR/redis"; : > "$DOCKER_STACKS_DIR/redis/compose.yaml"
    REVERT_DRY_RUN=1 REVERT_ASSUME_YES=1 run bash "${PROJECT_ROOT}/docker/redis-revert.sh"
    assert_success
    assert_output --partial "dry-run"
    ! grep -q 'compose.* down' "$CALLS"
    [ -d "$DOCKER_STACKS_DIR/redis" ]
}
@test "arcane-revert --dry-run: mostra o compose down e preserva o diretório" {
    mkdir -p "$DOCKER_STACKS_DIR/arcane"; : > "$DOCKER_STACKS_DIR/arcane/compose.yaml"
    REVERT_DRY_RUN=1 REVERT_ASSUME_YES=1 run bash "${PROJECT_ROOT}/docker/arcane-revert.sh"
    assert_success
    assert_output --partial "dry-run"
    ! grep -q 'compose.* down' "$CALLS"
    [ -d "$DOCKER_STACKS_DIR/arcane" ]
}
@test "haproxy-revert --dry-run: preserva o certificado" {
    mkdir -p "$TD/cert" "$DOCKER_STACKS_DIR/haproxy"; : > "$DOCKER_STACKS_DIR/haproxy/compose.yaml"
    HAPROXY_CERT_DIR="$TD/cert" REVERT_DRY_RUN=1 REVERT_ASSUME_YES=1 run bash "${PROJECT_ROOT}/docker/haproxy-revert.sh"
    assert_success
    assert_output --partial "Certificado em $TD/cert preservado"
    [ -d "$TD/cert" ]
}
