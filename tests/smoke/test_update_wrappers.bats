#!/usr/bin/env bats
# tests/smoke/test_update_wrappers.bats - wrappers suap-update.sh (deb|rpm|arch)
setup() {
    load '../test_helper/common-setup'
}
@test "wrappers diferem apenas no cabeçalho e no DISTRO_TYPE" {
    for d in rpm arch; do
        run bash -c "diff <(grep -v -e '^# ' -e DISTRO_TYPE '${PROJECT_ROOT}/deb/suap-update.sh') <(grep -v -e '^# ' -e DISTRO_TYPE '${PROJECT_ROOT}/${d}/suap-update.sh')"
        assert_success
    done
}
@test "cada wrapper define seu DISTRO_TYPE" {
    for d in deb rpm arch; do
        grep -q "^export DISTRO_TYPE=\"${d}\"$" "${PROJECT_ROOT}/${d}/suap-update.sh"
    done
}
@test "wrappers e lib/update-common.sh passam em bash -n" {
    for f in deb/suap-update.sh rpm/suap-update.sh arch/suap-update.sh lib/update-common.sh; do
        bash -n "${PROJECT_ROOT}/${f}"
    done
}
@test "wrapper --help sai 0 com uso" {
    run env TERM=xterm SUAP_SETUP_ENV_FILE=/nonexistent bash "${PROJECT_ROOT}/deb/suap-update.sh" --help
    assert_success
    assert_output --partial "--rollback"
}
