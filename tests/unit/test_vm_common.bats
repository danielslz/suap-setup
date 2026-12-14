#!/usr/bin/env bats
# tests/unit/test_vm_common.bats - funções de lib/vm-common.sh
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    TD="$(mktemp -d)"
    source "${COMMON_SH}"
    source "${LIB_DIR}/vm-common.sh"
}
teardown() { rm -rf "$TD"; }

@test "suap_role_programs: união para app+celery" {
    run suap_role_programs app+celery
    assert_output "suap
celery_worker
celery_beat
celery_flower"
}
@test "suap_role_programs: nginx e redis não têm programas" {
    run suap_role_programs nginx
    assert_output ""
    run suap_role_programs redis
    assert_output ""
}
@test "suap_role_valid rejeita papel desconhecido" {
    run suap_role_valid banco
    assert_failure
    run suap_role_valid celery
    assert_success
}
@test "mask_secret nunca ecoa o valor" {
    run mask_secret "SenhaFicticia"
    assert_output "****"
    refute_output --partial "Senha"
}
@test "mask_url oculta a senha da URL" {
    run mask_url "redis://:SenhaFicticia@10.0.0.5:6379/3"
    assert_output "redis://:****@10.0.0.5:6379/3"
}
@test "env_set_var substitui, acrescenta, preserva linhas e aplica chmod 600" {
    printf '# comentário\nFOO=1\nOUTRA=x\n' > "$TD/.env"
    env_set_var "$TD/.env" FOO 2
    env_set_var "$TD/.env" NOVA y
    run cat "$TD/.env"
    assert_output "# comentário
FOO=2
OUTRA=x
NOVA=y"
    [ "$(stat -c %a "$TD/.env")" = "600" ]
    [ "$(ls "$TD"/.env.bak-* | wc -l)" -eq 1 ]
}
@test "render_supervisor_conf troca /opt pelos diretórios informados" {
    run render_supervisor_conf "${PROJECT_ROOT}/supervisor/suap.conf" /srv/x /srv/x/code
    assert_output --partial "command = /srv/x/scripts/run_suap.sh"
    assert_output --partial "directory = /srv/x/code/"
    assert_output --partial "/srv/x/logs/suap_out.log"
    refute_output --partial "/opt/"
}
@test "detect_pkg_manager: pip por padrão, uv por pyvenv.cfg, override por SUAP_PYTHON_PKG" {
    mkdir -p "$TD/v/bin"; : > "$TD/v/bin/pip"; chmod +x "$TD/v/bin/pip"
    run detect_pkg_manager "$TD/v"
    assert_output "pip"
    printf 'home = /usr/bin\nuv = 0.4.0\n' > "$TD/v/pyvenv.cfg"
    run detect_pkg_manager "$TD/v"
    assert_output "uv"
    SUAP_PYTHON_PKG=pip run detect_pkg_manager "$TD/v"
    assert_output "pip"
}
@test "ask_yes_no sem tty usa o padrão" {
    run ask_yes_no "Continuar?" s < /dev/null
    assert_success
    run ask_yes_no "Continuar?" n < /dev/null
    assert_failure
}
