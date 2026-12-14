#!/usr/bin/env bats
# tests/smoke/test_adopt.bats - `suap-setup host adopt` pelo dispatcher
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    unset SUAP_SETUP_DRY_RUN SUAP_NODE_ROLE
    TD="$(mktemp -d)"
    BIN="${PROJECT_ROOT}/bin/suap-setup"
    export SUAP_SETUP_ENV_FILE="$TD/.env" SUAP_SETUP_CONFIG_DIR="$TD/cfg" SUAP_SETUP_STATE_DIR="$TD/state"
    export SUAP_SETUP_NO_SUDO=1 SUAP_SUPERVISOR_CONF_DIR="$TD/conf.d"
    mkdir -p "$TD/conf.d" "$TD/stubs"
    printf 'BASE_DIR=%s/app\nSUAP_NODE_ROLE=app+celery\n' "$TD" > "$SUAP_SETUP_ENV_FILE"
    printf '#!/bin/sh\nexit 0\n' > "$TD/stubs/supervisorctl"; chmod +x "$TD/stubs/supervisorctl"
    export PATH="$TD/stubs:$PATH"
}
teardown() { rm -rf "$TD"; }
@test "host adopt --help sai 0" {
    run "$BIN" host adopt --help
    assert_success
    assert_output --partial "adopt"
}
@test "host adopt instala os 4 programas de app+celery e é idempotente" {
    run "$BIN" host adopt --yes --no-doctor
    assert_success
    [ "$(ls "$TD/conf.d" | wc -l)" -eq 4 ]
    run "$BIN" host adopt --yes --no-doctor
    assert_success
    [ ! -d "$TD/state/adopt-backups" ]
}
