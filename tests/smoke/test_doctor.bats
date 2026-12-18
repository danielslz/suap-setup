#!/usr/bin/env bats
# tests/smoke/test_doctor.bats - `suap-setup doctor` ponta a ponta com VM fictícia em diretório temporário
setup() {
    load '../test_helper/common-setup'
    export TERM=xterm
    unset SUAP_SETUP_DRY_RUN SUAP_SETUP_ENV_FILE SUAP_NODE_ROLE SUAP_NODE_MODE SUAP_PYTHON_PKG
    TD="$(mktemp -d)"
    BIN="${PROJECT_ROOT}/bin/suap-setup"
    export SUAP_SETUP_CONFIG_DIR="${TD}/cfg" SUAP_SETUP_STATE_DIR="${TD}/state"
    export SUAP_DETECT_ROOT="${TD}/root"
    BASE="${TD}/app"
    mkdir -p "${SUAP_SETUP_CONFIG_DIR}" "${SUAP_DETECT_ROOT}/etc/supervisor/conf.d" "${BASE}/scripts" "${BASE}/logs" \
        "${BASE}/suap" "${BASE}/venv/bin" "${TD}/stubs"
    # repositório git fictício do SUAP
    git -C "${BASE}/suap" init -q
    git -C "${BASE}/suap" -c user.name=t -c user.email=t@exemplo.invalid commit -q --allow-empty -m init
    echo "django" > "${BASE}/suap/requirements.txt"
    # virtualenv fictício com pip (sem uv)
    local b
    for b in python pip gunicorn celery flower; do printf '#!/bin/sh\necho 3.10.12\n' > "${BASE}/venv/bin/${b}"; chmod +x "${BASE}/venv/bin/${b}"; done
    # supervisor: confs e runners iguais ao modelo
    local p
    source "${COMMON_SH}"; source "${LIB_DIR}/vm-common.sh"
    for p in suap celery_worker celery_beat celery_flower; do
        render_supervisor_conf "${PROJECT_ROOT}/supervisor/${p}.conf" "${BASE}" "${BASE}/suap" > "${SUAP_DETECT_ROOT}/etc/supervisor/conf.d/${p}.conf"
        cp "${PROJECT_ROOT}/supervisor/run_${p}.sh" "${BASE}/scripts/"
        chmod +x "${BASE}/scripts/run_${p}.sh"
    done
    # o runner referenciado precisa ser o do BASE: o conf já foi renderizado com ${BASE}/scripts
    printf '#!/bin/sh\necho "suap RUNNING pid 1"\n' > "${TD}/stubs/supervisorctl"; chmod +x "${TD}/stubs/supervisorctl"
    export PATH="${TD}/stubs:${PATH}"
    ENVF="${TD}/cfg/.env"
    export SUAP_SETUP_ENV_FILE="${ENVF}"
    printf 'ID=ubuntu\nVERSION_ID="22.04"\n' > "${SUAP_DETECT_ROOT}/etc/os-release"
    printf 'BASE_DIR=%s\nSUAP_DIR=%s/suap\nVENV_DIR=%s/venv\nCELERY_BROKER_URL=redis://:SenhaFicticia@127.0.0.1:1/3\n' "${BASE}" "${BASE}" "${BASE}" > "${ENVF}"
    chmod 600 "${ENVF}"
    cp "${ENVF}" "${BASE}/.env"
}
teardown() { rm -rf "$TD"; }

@test "doctor --help sai 0 e cita --no-fetch" {
    run "$BIN" doctor --help
    assert_success
    assert_output --partial "--no-fetch"
}
@test "doctor: opção desconhecida sai 1" {
    run "$BIN" doctor --xpto
    assert_failure 1
}
@test "doctor: papel inválido sai 1" {
    run "$BIN" doctor --role banco
    assert_failure 1
    assert_output --partial "Papel inválido"
}
@test "doctor --role app: OK/WARN sem FAIL, reporta pip e não exige uv" {
    run "$BIN" doctor --role app --no-fetch
    assert_success
    assert_output --partial "[OK]"
    assert_output --partial "pip (uv não é necessário)"
    refute_output --partial "[FAIL]"
    assert_output --partial "Resumo:"
}
@test "doctor não vaza a senha do broker" {
    run "$BIN" doctor --role app+celery --no-fetch
    refute_output --partial "SenhaFicticia"
}
@test "doctor --role celery: broker inacessível gera FAIL e exit 1" {
    run "$BIN" doctor --role celery --no-fetch
    assert_failure 1
    assert_output --partial "[FAIL]"
    assert_output --partial "Broker inacessível"
}
@test "doctor: conf alterada gera WARN, não FAIL" {
    echo "; alterado" >> "${SUAP_DETECT_ROOT}/etc/supervisor/conf.d/suap.conf"
    run "$BIN" doctor --role app --no-fetch
    assert_success
    assert_output --partial "difere do modelo"
}
@test "doctor: conf ausente gera FAIL" {
    rm "${SUAP_DETECT_ROOT}/etc/supervisor/conf.d/suap.conf"
    run "$BIN" doctor --role app --no-fetch
    assert_failure 1
    assert_output --partial "Conf do programa suap não encontrada"
}
@test "doctor usa SUAP_NODE_ROLE do .env" {
    echo "SUAP_NODE_ROLE=app" >> "${ENVF}"
    run "$BIN" doctor --no-fetch
    assert_success
    assert_output --partial "Papel da VM: app"
}
@test "doctor --role redis lê redis.conf fictício" {
    mkdir -p "${SUAP_DETECT_ROOT}/etc/redis"
    printf 'bind 127.0.0.1\nport 1\nrequirepass SenhaRedisFicticia\n' > "${SUAP_DETECT_ROOT}/etc/redis/redis.conf"
    run "$BIN" doctor --role redis
    assert_output --partial "requirepass definido"
    refute_output --partial "SenhaRedisFicticia"
}
@test "doctor não altera o .env nem os arquivos do Supervisor" {
    before="$(find "${TD}/cfg" "${SUAP_DETECT_ROOT}" "${BASE}/scripts" -type f -exec cksum {} + | sort)"
    run "$BIN" doctor --role app+celery --no-fetch
    after="$(find "${TD}/cfg" "${SUAP_DETECT_ROOT}" "${BASE}/scripts" -type f -exec cksum {} + | sort)"
    [ "$before" = "$after" ]
}
@test "doctor --mode docker encaminha para suap-deploy.sh check" {
    export SUAP_DEPLOY_DIR="${TD}/inexistente"
    run "$BIN" doctor --mode docker
    assert_failure 1
    assert_output --partial "suap-deploy.sh check reportou falhas"
}
@test "doctor: flower é verificado como pacote Python (import flower), não como executável" {
    rm -f "${BASE}/venv/bin/flower"
    run "$BIN" doctor --role celery --no-fetch
    assert_output --partial "flower instalado no virtualenv"
    refute_output --partial "flower não encontrado"
}
@test "doctor: pacote flower ausente é FAIL" {
    printf '#!/bin/sh\n[ "$1" = "-c" ] && case "$2" in *flower*) exit 1;; esac\necho 3.10.12\n' > "${BASE}/venv/bin/python"
    run "$BIN" doctor --role celery --no-fetch
    assert_failure 1
    assert_output --partial "pacote flower não instalado"
}
@test "doctor: pyproject.toml com grupo prod dispensa requirements (pip novo)" {
    rm -f "${BASE}/suap/requirements.txt"
    printf '[dependency-groups]\nprod = ["gunicorn"]\n' > "${BASE}/suap/pyproject.toml"
    printf '#!/bin/sh\n[ "$1 $2" = "-m pip" ] && { echo "pip 25.2 from /x (python 3.12)"; exit 0; }\necho 3.12.0\n' > "${BASE}/venv/bin/python"
    run "$BIN" doctor --role celery --no-fetch
    assert_output --partial "pip install . --group prod"
    refute_output --partial "Nenhum arquivo de requirements"
}
@test "doctor: falha no git fetch avisa e sugere --ask-key, sem FAIL" {
    git -C "${BASE}/suap" remote add origin "${TD}/nao-existe.git"
    run "$BIN" doctor --role app
    assert_output --partial "git fetch falhou"
    assert_output --partial "--ask-key"
}
@test "doctor: commits pendentes no remoto geram WARN" {
    git init -q --bare "${TD}/remoto.git"
    git -C "${BASE}/suap" remote add origin "${TD}/remoto.git"
    git -C "${BASE}/suap" push -q -u origin HEAD 2>/dev/null
    git clone -q "${TD}/remoto.git" "${TD}/outro"
    git -C "${TD}/outro" -c user.name=t -c user.email=t@exemplo.invalid commit -q --allow-empty -m novo
    git -C "${TD}/outro" push -q origin HEAD 2>/dev/null
    run "$BIN" doctor --role app
    assert_output --partial "1 commit(s) pendentes"
}
@test "doctor: branch diferente de SUAP_GIT_BRANCH gera WARN" {
    printf 'SUAP_GIT_BRANCH=outra-branch\n' >> "${ENVF}"
    run "$BIN" doctor --role app --no-fetch
    assert_output --partial "difere de SUAP_GIT_BRANCH"
}
@test "doctor --role nginx: upstream inacessível é FAIL" {
    mkdir -p "${SUAP_DETECT_ROOT}/etc/nginx/sites-enabled"
    printf 'upstream suap_server {\n  server 127.0.0.1:1;\n}\n' > "${SUAP_DETECT_ROOT}/etc/nginx/sites-enabled/suap"
    printf '#!/bin/sh\nexit 0\n' > "${TD}/stubs/nginx"; chmod +x "${TD}/stubs/nginx"
    run "$BIN" doctor --role nginx
    assert_failure 1
    assert_output --partial "Upstream inacessível: 127.0.0.1:1"
    assert_output --partial "nginx -t: configuração válida"
}
@test "doctor --role nginx: sem nginx instalado é FAIL" {
    PATH="${TD}/stubs:/usr/bin:/bin" run bash -c 'command -v nginx >/dev/null && exit 99; exec "$0" doctor --role nginx' "$BIN"
    [ "$status" -ne 99 ] || skip "nginx instalado no host de teste"
    assert_failure 1
    assert_output --partial "nginx não instalado"
}
@test "doctor: .env dos runners ilegível para o usuário do Supervisor gera WARN" {
    id nobody > /dev/null 2>&1 || skip "usuário nobody ausente"
    local c
    for c in "${SUAP_DETECT_ROOT}"/etc/supervisor/conf.d/*.conf; do sed -i 's/^user = .*/user = nobody/' "$c"; done
    chmod 600 "${BASE}/.env"
    run "$BIN" doctor --role app --no-fetch
    assert_output --partial "não é legível pelo usuário dos runners (nobody)"
}
@test "doctor: .env dos runners legível pelo usuário do Supervisor não avisa" {
    id nobody > /dev/null 2>&1 || skip "usuário nobody ausente"
    local c
    for c in "${SUAP_DETECT_ROOT}"/etc/supervisor/conf.d/*.conf; do sed -i 's/^user = .*/user = nobody/' "$c"; done
    chmod 644 "${BASE}/.env"
    run "$BIN" doctor --role app --no-fetch
    refute_output --partial "não é legível pelo usuário dos runners"
}
@test "doctor --check-db: sem pendências e banco acessível é OK" {
    : > "${BASE}/suap/manage.py"
    run "$BIN" doctor --role app --no-fetch --check-db
    assert_output --partial "Banco acessível e sem migrations pendentes"
}
@test "doctor --check-db: migrations pendentes geram WARN" {
    : > "${BASE}/suap/manage.py"
    printf '#!/bin/sh\n[ "$1" = "manage.py" ] && exit 1\necho 3.12.0\n' > "${BASE}/venv/bin/python"
    run "$BIN" doctor --role app --no-fetch --check-db
    assert_output --partial "Há migrations pendentes"
}
@test "doctor --check-db: erro de banco gera WARN com a causa" {
    : > "${BASE}/suap/manage.py"
    printf '#!/bin/sh\n[ "$1" = "manage.py" ] && { echo "django.db.utils.OperationalError: connection refused"; exit 1; }\necho 3.12.0\n' > "${BASE}/venv/bin/python"
    run "$BIN" doctor --role app --no-fetch --check-db
    assert_output --partial "migrate --check falhou: django.db.utils.OperationalError"
}
@test "doctor sem --check-db não executa o manage.py" {
    : > "${BASE}/suap/manage.py"
    printf '#!/bin/sh\n[ "$1" = "manage.py" ] && { echo EXECUTOU > "%s/manage.log"; exit 1; }\necho 3.12.0\n' "$TD" > "${BASE}/venv/bin/python"
    run "$BIN" doctor --role app --no-fetch
    [ ! -e "$TD/manage.log" ]
}
# ---------- processo mais antigo que o runner ----------
stale_setup() {
    sleep 60 &
    SLEEP_PID=$!
    printf '#!/bin/sh\nif [ "$1" = "pid" ]; then echo %s; exit 0; fi\necho "suap RUNNING pid 1"\n' "$SLEEP_PID" > "${TD}/stubs/supervisorctl"
    chmod +x "${TD}/stubs/supervisorctl"
}
@test "doctor: runner alterado depois do início do processo gera WARN com o comando de restart" {
    stale_setup
    touch -d '+1 hour' "${BASE}/scripts/run_suap.sh"
    run "$BIN" doctor --role app --no-fetch
    kill "$SLEEP_PID" 2> /dev/null || true
    assert_output --partial "alterado depois de o processo iniciar"
    assert_output --partial "supervisorctl restart suap"
}
@test "doctor: runner mais antigo que o processo não avisa" {
    stale_setup
    touch -d '-1 hour' "${BASE}/scripts/run_suap.sh" "${BASE}/.env"
    run "$BIN" doctor --role app --no-fetch
    kill "$SLEEP_PID" 2> /dev/null || true
    refute_output --partial "alterado depois de o processo iniciar"
}
@test "doctor: .env alterado depois só importa se o runner o lê" {
    stale_setup
    touch -d '-1 hour' "${BASE}/scripts/run_suap.sh"
    touch -d '+1 hour' "${BASE}/.env"
    run "$BIN" doctor --role app --no-fetch
    assert_output --partial "${BASE}/.env alterado depois"
    printf '#!/bin/bash\necho runner sem leitura de ambiente\n' > "${BASE}/scripts/run_suap.sh"
    chmod +x "${BASE}/scripts/run_suap.sh"
    touch -d '-1 hour' "${BASE}/scripts/run_suap.sh"
    run "$BIN" doctor --role app --no-fetch
    kill "$SLEEP_PID" 2> /dev/null || true
    refute_output --partial "alterado depois de o processo iniciar"
}
