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
@test "pyproject_has_group: encontra o grupo só em [dependency-groups]" {
    printf '[project]\nprod = 1\n\n[dependency-groups]\ndev = ["x"]\nprod = ["y"]\n' > "$TD/pyproject.toml"
    run pyproject_has_group "$TD" prod
    assert_success
    run pyproject_has_group "$TD" dev
    assert_success
    run pyproject_has_group "$TD" outro
    assert_failure
}
@test "pyproject_has_group: ignora chave fora de [dependency-groups] e arquivo ausente" {
    printf '[project]\nprod = 1\n' > "$TD/pyproject.toml"
    run pyproject_has_group "$TD" prod
    assert_failure
    run pyproject_has_group "$TD/nada" prod
    assert_failure
}
@test "pip_supports_groups: 25.1 em diante" {
    for v in "25.1 0" "25.2 0" "26.0 0"; do
        printf '#!/bin/sh\necho "pip %s from /x (python 3.12)"\n' "${v% *}" > "$TD/py"; chmod +x "$TD/py"
        run pip_supports_groups "$TD/py"
        assert_success
    done
    for v in 25.0.1 24.3 22.0.2; do
        printf '#!/bin/sh\necho "pip %s from /x (python 3.12)"\n' "$v" > "$TD/py"
        run pip_supports_groups "$TD/py"
        assert_failure
    done
}
@test "git_ssh_prepare modo não interativo: BatchMode, sem prompt e sem agente" {
    unset GIT_SSH_COMMAND SUAP_GIT_SSH_KEY
    git_ssh_prepare 0
    [ "$GIT_TERMINAL_PROMPT" = "0" ]
    [ "$GIT_SSH_COMMAND" = "ssh -o BatchMode=yes" ]
}
@test "git_ssh_prepare modo não interativo com chave: usa -i e IdentitiesOnly" {
    unset GIT_SSH_COMMAND
    : > "$TD/chave"
    SUAP_GIT_SSH_KEY="$TD/chave" git_ssh_prepare 0
    [[ "$GIT_SSH_COMMAND" == *"-i $TD/chave"*"IdentitiesOnly=yes"* ]]
}
@test "git_ssh_prepare: chave inexistente falha" {
    SUAP_GIT_SSH_KEY="$TD/nao-existe" run git_ssh_prepare 0
    assert_failure
    assert_output --partial "não legível"
}
@test "git_ssh_prepare interativo sem SUAP_GIT_SSH_KEY: não faz nada" {
    unset GIT_SSH_COMMAND SUAP_GIT_SSH_KEY
    git_ssh_prepare 1
    [ -z "${GIT_SSH_COMMAND:-}" ]
}
@test "git_ssh_prepare interativo com chave: ssh-agent + ssh-add e limpeza" {
    mkdir -p "$TD/bin"
    printf '#!/bin/sh\necho "SSH_AGENT_PID=99999; export SSH_AGENT_PID;"\n' > "$TD/bin/ssh-agent"
    printf '#!/bin/sh\necho "$@" > "%s/added"\n' "$TD" > "$TD/bin/ssh-add"
    chmod +x "$TD/bin/"*
    : > "$TD/chave"
    PATH="$TD/bin:$PATH"
    SUAP_GIT_SSH_KEY="$TD/chave"
    git_ssh_prepare 1 < /dev/null || true
    # sem tty o preparo recusa; com SSH_ASKPASS definido segue
    SSH_ASKPASS=/bin/true git_ssh_prepare 1 < /dev/null
    grep -q "$TD/chave" "$TD/added"
    [[ "$GIT_SSH_COMMAND" == *"-i $TD/chave"* ]]
    [ "$_GIT_AGENT_PID" = "99999" ]
    git_ssh_cleanup
    [ -z "$_GIT_AGENT_PID" ]
}
@test "env_expand_value (common.sh): sem eval, ${VAR}, \$HOME e aspas" {
    source "${COMMON_SH}"
    BASE_X=/srv/b
    [ "$(env_expand_value '${BASE_X}/suap')" = "/srv/b/suap" ]
    [ "$(env_expand_value '$HOME/p')" = "$HOME/p" ]
    [ "$(env_expand_value '~/p')" = "$HOME/p" ]
    [ "$(env_expand_value '"abc"')" = "abc" ]
    [ "$(env_expand_value "'\${BASE_X}'")" = '${BASE_X}' ]
    [ "$(env_expand_value 'a;touch '"$TD"'/X;b')" = "a;touch $TD/X;b" ]
    [ ! -e "$TD/X" ]
    [ "$(env_expand_value 'p&$x`id`')" = 'p&$x`id`' ]
}
@test "load_env_file: valor com ; e \$() não executa comando" {
    source "${COMMON_SH}"
    printf 'SEGREDO_X=a;touch %s/Y;$(touch %s/Z)\nOUTRO=${SEGREDO_X}-ok\n' "$TD" "$TD" > "$TD/e.env"
    load_env_file "$TD/e.env"
    [ ! -e "$TD/Y" ]
    [ ! -e "$TD/Z" ]
    [[ "$OUTRO" == *"-ok" ]]
}
@test "file_readable_by: dono, grupo, outros e root" {
    id nobody > /dev/null 2>&1 || skip "usuário nobody ausente"
    : > "$TD/f"
    chmod 600 "$TD/f"
    run file_readable_by nobody "$TD/f"
    assert_failure
    chmod 644 "$TD/f"
    run file_readable_by nobody "$TD/f"
    assert_success
    chmod 600 "$TD/f"
    run file_readable_by root "$TD/f"
    assert_success
    run file_readable_by "$(id -un)" "$TD/f"
    assert_success
    run file_readable_by nobody "$TD/nao-existe"
    assert_failure
}
@test "supervisor_conf_user lê user= do conf" {
    printf '[program:x]\nuser = www-data\ncommand = /x\n' > "$TD/x.conf"
    [ "$(supervisor_conf_user "$TD/x.conf")" = "www-data" ]
    printf '[program:y]\ncommand = /x\n' > "$TD/y.conf"
    [ -z "$(supervisor_conf_user "$TD/y.conf")" ]
}
