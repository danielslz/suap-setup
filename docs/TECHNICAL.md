# Documentação Técnica — SUAP Setup

## Índice

1. [Visão Geral da Arquitetura](#visão-geral-da-arquitetura)
2. [Biblioteca Compartilhada (lib/common.sh)](#biblioteca-compartilhada)
3. [Wrapper Principal (setup.sh)](#wrapper-principal)
   - [Comando `suap-setup` (dispatcher), caminhos e releases](#comando-suap-setup-dispatcher-caminhos-e-releases)
4. [Ambiente de Desenvolvimento — Nativo](#ambiente-de-desenvolvimento-nativo)
5. [Ambiente de Produção — Nativo](#ambiente-de-produção-nativo)
   - [Gerenciamento de VMs existentes: `doctor`, `configure` e `host adopt`](#gerenciamento-de-vms-existentes-doctor-configure-e-host-adopt)
6. [Instalação de Redis](#instalação-de-redis)
7. [Instalação de Nginx](#instalação-de-nginx)
8. [Instalação de PostgreSQL](#instalação-de-postgresql)
9. [Ambiente Docker — Desenvolvimento](#ambiente-docker--desenvolvimento)
10. [Ambiente Docker — Produção](#ambiente-docker--produção)
11. [Instalação do Docker](#instalação-do-docker)
12. [Stacks Docker Compose](#stacks-docker-compose)
    - [Dockhand — Gerenciamento Docker via Web](#dockhand)
13. [Arcane — Gerenciamento Docker via Web](#arcane)
14. [MinIO — Object Storage S3-compatível](#minio-object-storage)
15. [Configuração Nginx Detalhada](#configuração-nginx-detalhada)
16. [Configuração Supervisor Detalhada](#configuração-supervisor-detalhada)
17. [Variáveis de Ambiente](#variáveis-de-ambiente)
18. [Testes Automatizados](#testes-automatizados)

---

## Visão Geral da Arquitetura

O projeto suap-setup é uma coleção de scripts Bash que automatizam a configuração
completa do ambiente SUAP em múltiplas plataformas. A arquitetura segue o princípio
de separação de responsabilidades:

```
┌─────────────────────────────────────────────────────────────────────┐
│                        setup.sh (Wrapper)                           │
│  ┌───────────────────────────────────────────────────────────────┐  │
│  │ 1. Carrega lib/common.sh                                      │  │
│  │ 2. Detecta OS/distribuição                                    │  │
│  │ 3. Exibe menu adaptativo                                      │  │
│  │ 4. Coleta variáveis via wizard interativo                     │  │
│  │ 5. Roteia para o script correto                               │  │
│  └───────────────────────────────────────────────────────────────┘  │
└───────────┬─────────┬─────────┬───────────┬──────────┬──────────────┘
            │         │         │           │          │
      ┌─────▼───┐ ┌───▼───┐ ┌───▼───┐  ┌────▼────┐ ┌───▼──────┐
      │  deb/   │ │ rpm/  │ │ arch/ │  │ macos/  │ │ docker/  │
      │(Debian) │ │(RHEL) │ │(Arch) │  │(macOS)  │ │(Docker)  │
      └─────────┘ └───────┘ └───────┘  └─────────┘ └──────────┘
```

**Princípios de design:**

- **Detecção automática**: o wrapper identifica a plataforma e exibe apenas opções disponíveis
- **Idempotência**: toda etapa verifica o estado antes de agir; re-execuções são seguras
- **Centralização**: variáveis em `.env` único, funções em `lib/common.sh`
- **Feedback visual**: verde para ações, amarelo para pulos, vermelho para erros
- **Halt em falhas**: falhas críticas encerram imediatamente (sem estado inconsistente)

### Plataformas Suportadas

| Plataforma | Desenvolvimento | Produção | Redis | Nginx | Docker |
|------------|:-:|:-:|:-:|:-:|:-:|
| Debian/Ubuntu | ✅ | ✅ | ✅ | ✅ | ✅ |
| Fedora/RHEL/CentOS/AlmaLinux/Rocky | ✅ | ✅ | ✅ | ✅ | ✅ |
| Arch/Manjaro/EndeavourOS | ✅ | ✅ | ✅ | ✅ | ✅ |
| macOS (Homebrew) | ✅ | ❌ | ❌ | ❌ | ✅ |

---

## Biblioteca Compartilhada

**Arquivo:** `lib/common.sh`

Módulo central sourced por todos os scripts. Provê funções reutilizáveis organizadas em categorias:

### Funções de Output

| Função | Cor | Uso |
|--------|-----|-----|
| `msg_action(msg)` | Verde | Ação sendo executada no momento |
| `msg_skip(msg)` | Amarelo | Etapa pulada (já concluída anteriormente) |
| `msg_error(msg)` | Vermelho | Erro que pode resultar em encerramento |

As cores são geradas via `tput` (compatível com qualquer terminal que suporte ANSI):

```bash
GREEN=$(tput setaf 2)
YELLOW=$(tput setaf 3)
RED=$(tput setaf 1)
NO_COLOR=$(tput sgr0)
```

### Funções de Gerenciamento do .env

| Função | Descrição |
|--------|-----------|
| `require_env_file(path)` | Verifica existência; exit 1 se ausente |
| `load_env_file(path)` | Carrega variáveis com expansão de referências (sem `eval`, via `env_expand_value`) |
| `env_expand_value(valor)` | Expande aspas, `${NOME}`, `$HOME` e `~/` sem executar o conteúdo |
| `create_default_env(path)` | Cria .env com valores padrão (legado) |
| `interactive_env_wizard(path)` | Wizard interativo para criação do .env |
| `ensure_env_for_option(path, option)` | Coleta apenas variáveis necessárias para a opção |
| `resolve_git_url(path)` | Garante SUAP_GIT_URL disponível (lê do .env ou solicita) |

**Fluxo do `ensure_env_for_option`:**

1. Carrega .env existente (se houver)
2. Verifica quais variáveis estão faltando para a opção escolhida
3. Solicita apenas as variáveis ausentes via prompt interativo
4. Grava o .env atualizado com comentários descritivos
5. Exibe confirmação com os valores configurados

### Funções de Detecção de Sistema

| Função | Descrição |
|--------|-----------|
| `detect_distro()` | Define `DISTRO_TYPE` e `DISTRO_NAME` |
| `get_supervisor_conf_dir()` | Retorna caminho do Supervisor por distro |
| `get_nginx_conf_path()` | Retorna caminho de destino do Nginx |
| `is_pkg_installed(pkg)` | Verifica se pacote está instalado |
| `check_all_packages_installed(...)` | Verifica lista de pacotes |
| `check_docker_available()` | Verifica Docker + oferece instalação |

### Funções de Gerenciamento de Usuário

| Função | Descrição |
|--------|-----------|
| `ensure_www_data_uid_gid()` | Garante que www-data possui UID 33 e GID 33 |

**Algoritmo de `ensure_www_data_uid_gid`:**

```
1. Se DISTRO_TYPE == "macos" → msg_skip e retornar (não se aplica)
2. Verificar se outro usuário já usa UID 33:
   - Se sim → msg_error + exit 1 (conflito)
3. Verificar se outro grupo já usa GID 33:
   - Se sim → msg_error + exit 1 (conflito)
4. Se www-data não existe:
   - groupadd -g 33 www-data
   - useradd -u 33 -g www-data -s /usr/sbin/nologin -d /nonexistent www-data
5. Se www-data existe mas UID ≠ 33 ou GID ≠ 33:
   - Salvar OLD_UID/OLD_GID
   - groupmod -g 33 / usermod -u 33
   - find para atualizar propriedade de arquivos em SUAP_DIR, VENV_DIR, BASE_DIR/logs
6. Se www-data já possui UID 33 e GID 33 → msg_skip
```

**Requer variáveis definidas:** `DISTRO_TYPE`, `SUAP_DIR`, `VENV_DIR`, `BASE_DIR`

> **Compatibilidade com suap_deploy:** O UID/GID 33 é exigido para que os volumes
> compartilhados entre o host e containers Docker (usados pelo suap_deploy) mantenham
> permissões consistentes.

**Algoritmo de detecção (`detect_distro`):**

```
1. uname -s == "Darwin" → DISTRO_TYPE="macos"
2. Caso contrário, ler /etc/os-release:
   - ID ou ID_LIKE contém "debian" ou "ubuntu" → "deb"
   - ID ou ID_LIKE contém "rhel", "fedora", "centos", "alma" ou "rocky" → "rpm"
   - ID ou ID_LIKE contém "arch" → "arch"
   - Nenhum match → exit 3 (não suportada)
3. Se /etc/os-release não existe e não é macOS → exit 3
```

---

## Wrapper Principal

**Arquivo:** `setup.sh`

Menu interativo do projeto, que automatiza toda a cadeia de configuração. É o que `suap-setup menu` executa; `bash setup.sh` num clone git continua válido. Os demais comandos do `suap-setup` (rotas para cada script) estão na seção seguinte.

### Fluxo de Execução Detalhado

```
1. Determina SCRIPT_DIR (diretório raiz do repositório)
2. Source lib/common.sh (carrega todas as funções utilitárias)
3. Detecta distribuição/OS via detect_distro()
4. Exibe menu adaptativo conforme plataforma:
   - Linux: 18 opções agrupadas em seções (Ambiente SUAP, Serviços no host, Via Docker)
   - macOS: 8 opções (dev e as opções Via Docker, incluindo arcane, redis e postgres docker)
5. Valida entrada do usuário
6. Traduz a opção exibida (sequencial) para o id interno via lista `MENU_IDS`
7. Coleta variáveis via ensure_env_for_option (wizard se necessário)
8. Carrega .env completo com load_env_file
9. Determina path do script alvo baseado em DISTRO_TYPE + opção
10. Verifica existência do script (exit 2 se não encontrado)
11. Executa o script via bash
```

### Mapeamento de Opções

**Id interno (igual em Linux e macOS; o número exibido no menu é sequencial e segue a ordem das seções):**

| Id interno | Script | Variáveis necessárias |
|-------|--------|----------------------|
| 1 | `{distro}/suap-dev.sh` | PYTHON_VERSION, BASE_DIR, SUAP_DIR, VENV_DIR, SUAP_GIT_URL |
| 2 | `{distro}/suap-prod.sh` | Todas as de dev + GUNICORN_*, CELERY_* |
| 3 | `{distro}/install-redis.sh` | Nenhuma |
| 4 | `{distro}/install-nginx.sh` | Nenhuma |
| 5 | `docker/dev/docker-setup.sh` | SUAP_DIR, SUAP_GIT_URL, SUAP_IMAGE, SUAP_PDF_IMAGE, SUAP_AI_IMAGE |
| 6 | `docker/prod/docker-setup.sh` | SUAP_DEPLOY_DIR, SUAP_DEPLOY_GIT_URL |
| 7 | `docker/dockhand-setup.sh` | Nenhuma |
| 8 | `{distro}/suap-update.sh` | PYTHON_VERSION, BASE_DIR, SUAP_DIR, VENV_DIR |
| 9 | `{distro}/install-postgres.sh` | POSTGRES_VERSION |
| 10 | `docker/minio-setup.sh` | SUAP_MINIO_DIR, SUAP_MINIO_GIT_URL |
| 11 | `docker/redis-setup.sh` | nenhuma (opcionais: REDIS_DOCKER_PORT, REDIS_DOCKER_PASSWORD, REDIS_DOCKER_IMAGE) |
| 16 | `lib/cmd-doctor.sh` | `.env` (opcionais: SUAP_NODE_ROLE, SUAP_NODE_MODE) |
| 17 | `lib/cmd-configure.sh` | nenhuma (grava o `.env` da VM) |
| 18 | `lib/cmd-adopt.sh` | `.env` com SUAP_NODE_ROLE, BASE_DIR, SUAP_DIR |
| 15 | `docker/arcane-agent-setup.sh` | nenhuma (opcionais: ARCANE_MANAGER_URL, ARCANE_AGENT_TOKEN, ARCANE_AGENT_PORT, ARCANE_AGENT_IMAGE, ARCANE_AGENT_PROJECTS_DIR, ARCANE_ANALYTICS_DISABLED) |
| 14 | `docker/haproxy-setup.sh` | nenhuma (opcionais: HAPROXY_BACKENDS, HAPROXY_SERVER_NAME, HAPROXY_TLS, HAPROXY_CERT_DIR, HAPROXY_*_PORT, HAPROXY_STATS_AUTH, HAPROXY_IMAGE) |
| 13 | `docker/arcane-setup.sh` | nenhuma (opcionais: ARCANE_PORT, ARCANE_IMAGE, ARCANE_PROJECTS_DIR, ARCANE_APP_URL, ARCANE_ENCRYPTION_KEY) |
| 12 | `docker/postgres-setup.sh` | nenhuma (opcionais: POSTGRES_VERSION, POSTGRES_DOCKER_PORT, POSTGRES_DOCKER_DB, POSTGRES_DOCKER_USER, POSTGRES_DOCKER_PASSWORD, POSTGRES_DOCKER_IMAGE) |

**macOS (opção exibida → id interno):**

| Opção exibida | Opção interna | Script |
|:---:|:---:|--------|
| 1 | 1 | `macos/suap-dev.sh` |
| 2 | 5 | `docker/dev/docker-setup.sh` |
| 3 | 6 | `docker/prod/docker-setup.sh` |
| 4 | 7 | `docker/dockhand-setup.sh` |
| 5 | 13 | `docker/arcane-setup.sh` |
| 6 | 10 | `docker/minio-setup.sh` |
| 7 | 11 | `docker/redis-setup.sh` |
| 8 | 12 | `docker/postgres-setup.sh` |

---

## Comando `suap-setup` (dispatcher), caminhos e releases
**Arquivos:** `bin/suap-setup`, `lib/paths.sh`, `lib/release.sh`, `lib/cmd-self-update.sh`, `lib/cmd-config.sh`, `install.sh`, `completions/suap-setup.bash`, `scripts/build-release.sh`, `.github/workflows/release.yml`
O `suap-setup` é um único ponto de entrada que apenas roteia para os scripts existentes; nenhum deles mudou de comportamento. `bash setup.sh`, `bash docker/prod/suap-deploy.sh` e os demais scripts continuam válidos em um clone git. O dispatcher resolve a raiz física (seguindo symlinks, compatível com bash 3.2), exporta `SUAP_SETUP_ROOT`, carrega `lib/common.sh` e executa o alvo com `exec bash <script> "$@"`.
### Tabela de rotas
| Comando | Script executado |
|---|---|
| `menu` | `setup.sh` |
| `host dev\|prod\|update\|redis\|nginx\|postgres` | `<deb\|rpm\|arch\|macos>/suap-dev.sh`, `suap-prod.sh`, `suap-update.sh`, `install-redis.sh`, `install-nginx.sh`, `install-postgres.sh` (a pasta vem de `detect_distro`) |
| `docker dev\|prod\|install` | `docker/dev/docker-setup.sh`, `docker/prod/docker-setup.sh`, `docker/install-docker.sh` |
| `stack redis\|postgres\|dockhand\|arcane\|arcane-agent\|haproxy\|minio` | `docker/<nome>-setup.sh` |
| `deploy <comando…>` | `docker/prod/suap-deploy.sh` |
| `node configure [opções]` | `docker/prod/configure-node.sh` |
| `revert host <alvo>` | `<distro>/<script>-revert.sh` |
| `revert docker <alvo>` | `docker/dev/docker-setup-revert.sh`, `docker/prod/docker-setup-revert.sh`, `docker/install-docker-revert.sh` |
| `revert stack <nome>` | `docker/<nome>-revert.sh` |
| `revert <nome>` | `docker/<nome>-revert.sh` para `redis`, `postgres`, `dockhand`, `arcane`, `arcane-agent`, `haproxy`, `minio` |
| `doctor …` | `lib/cmd-doctor.sh …` |
| `configure …` | `lib/cmd-configure.sh …` |
| `host adopt …` | `lib/cmd-adopt.sh …` |
| `config path` | imprime o `.env` e o diretório de estado resolvidos (2 linhas) |
| `config migrate …` | `lib/cmd-config.sh migrate …` |
| `self-update …` | `lib/cmd-self-update.sh …` |
| `version` | imprime `suap-setup <versão>` |
| `completion bash` | imprime `completions/suap-setup.bash` |
| `help` | uso |
`revert redis` e `revert postgres` sem grupo apontam para o stack Docker. No grupo `host` só existe a reversão de `dev` (`<distro>/suap-dev-revert.sh`); outros alvos de host terminam com "Script não encontrado" (código 2). Alvo ou grupo desconhecido sai com código 2, e `config migrate` / `self-update` em uma árvore sem `lib/cmd-*.sh` respondem "Comando não disponível nesta instalação." com código 2.
### Resolução de configuração e estado
`lib/paths.sh` só calcula e ecoa caminhos (sem `source` de outros arquivos). A instalação por tarball é detectada pelo arquivo `VERSION` na raiz; em um clone git ele não existe.
| Item | Linux | macOS |
|---|---|---|
| `.env` (config dir) | `/etc/suap-setup/.env` | `~/.config/suap-setup/.env` |
| Estado | `/var/lib/suap-setup` | `~/.local/state/suap-setup` |
Precedência do `.env`: (1) `SUAP_SETUP_ENV_FILE`; (2) `${SUAP_SETUP_CONFIG_DIR}/.env`, se existir; (3) `<raiz>/.env` do clone, se existir; (4) destino de criação: instalação por tarball usa o diretório de configuração, clone usa `<raiz>/.env`. O `lib/common.sh` exporta `SUAP_SETUP_ENV_FILE` ao ser carregado, e os scripts passaram a usar `"${SUAP_SETUP_ENV_FILE}"` no lugar de `"${SCRIPT_DIR}/.env"`. `create_default_env` cria o diretório pai e aplica `chmod 600`.
Precedência do estado (`_manifest_state_dir`): (1) `SUAP_SETUP_STATE_DIR`; (2) diretório de estado novo, se já tiver manifestos; (3) `<raiz>/.state` do clone, se existir e tiver arquivos; (4) criação: tarball usa o diretório novo, clone usa `<raiz>/.state` com fallback para o diretório padrão. Depois de `config migrate`, o diretório novo vence e o clone passa a enxergar os mesmos dados.
`config migrate [--from DIR] [--dry-run]` copia `.env` e `.state/*` para os caminhos novos, nunca sobrescreve um destino existente, aplica modo 600 ao `.env` e ao `arcane.key` e não altera o clone. Sem `--from`, só procura `~/suap-setup` (e o do `SUDO_USER`) e sugere. `install.sh --migrate-from DIR` chama o mesmo comando (com `env -u SUAP_SETUP_ENV_FILE`, para o filho resolver o destino novo).
### Layout de `/opt/suap-setup` e instalação
```
/opt/suap-setup/
├── releases/
│   ├── v1.2.2/
│   └── v1.2.3/            # raiz com bin/, lib/, VERSION, ...
├── current -> releases/v1.2.3     # symlink relativo
└── previous                        # arquivo com a tag anterior (ex.: v1.2.2)
/usr/local/bin/suap-setup -> /opt/suap-setup/current/bin/suap-setup
/usr/share/bash-completion/completions/suap-setup -> /opt/suap-setup/current/completions/suap-setup.bash
```
No macOS os mesmos elementos ficam em `~/.local/share/suap-setup` e `~/.local/bin/suap-setup`, sem `sudo` e sem completion automática. `install.sh` baixa e verifica como usuário comum e só usa `sudo` para escrever no prefixo quando ele não é gravável. Cria os diretórios de configuração e estado com dono `SUDO_USER` e modo 700. Mantém as 3 releases mais recentes, sem nunca remover `current` nem `previous`. Opções: `--prefix`, `--bin-dir`, `--config-dir`, `--state-dir`, `--completion-dir`, `--version`, `--from-dir`, `--migrate-from`, `--no-completion`.
### Fluxo de release
```
git tag vX.Y.Z && git push origin vX.Y.Z
  → workflow release.yml (tags v[0-9]+.[0-9]+.[0-9]+*)
      1. job test: bash tests/run_tests.sh
      2. job release: valida a tag (^vX.Y.Z(-sufixo)?$)
      3. scripts/build-release.sh <tag> --out dist
      4. gh release create <tag> dist/* (--prerelease se a tag tiver "-")
```
Assets de cada release: `suap-setup-vX.Y.Z.tar.gz` (diretório raiz `suap-setup-vX.Y.Z/`, com `VERSION` sem o `v`), `install.sh` avulso (para `curl | sudo bash`) e `SHA256SUMS`. O tarball sai de `git archive` e de `.gitattributes` (`export-ignore` para `tests/`, `.github/`, `.kiro/`, `scripts/`, `.gitattributes` e `.gitignore`), é reprodutível (`--sort=name --owner=0 --group=0 --numeric-owner --mtime`) e usa `shasum -a 256` quando não há `sha256sum`. Limite assumido: o `SHA256SUMS` vem do mesmo host do tarball, então protege contra corrupção e truncamento, não contra uma release comprometida; assinatura (minisign/cosign) está fora do escopo.
### `self-update` e rollback
| Opção | Efeito |
|---|---|
| (nenhuma) | instala a última release **estável** |
| `--check` | só informa a versão instalada e a disponível |
| `--version vX.Y.Z` | fixa uma versão (aceita pré-release e downgrade) |
| `--rollback` | troca `current` pela tag guardada em `previous` |
A última release é resolvida seguindo o redirecionamento de `<releases>/latest` (`curl -fsSIL -o /dev/null -w '%{url_effective}'`), sem a API do GitHub (sem limite anônimo e sem `jq`). O download usa `--connect-timeout 10 --max-time 300`. Tarball e `SHA256SUMS` são baixados e conferidos em um diretório temporário antes de qualquer escrita, de modo que erro de rede ou checksum deixa a instalação intacta (saída 1). A troca atualiza o symlink `current` e o arquivo `previous`, e depois remove releases antigas. Em um clone git (a raiz não está dentro de `releases/`), o `self-update` recusa e explica como migrar.
### Variáveis `SUAP_SETUP_*`
| Variável | Uso |
|---|---|
| `SUAP_SETUP_ENV_FILE` | caminho completo do `.env` (vence todas as outras regras) |
| `SUAP_SETUP_CONFIG_DIR` | diretório de configuração (contém o `.env`) |
| `SUAP_SETUP_STATE_DIR` | diretório de estado (manifestos, `arcane.key`) |
| `SUAP_SETUP_ROOT` | raiz da instalação; exportada pelo dispatcher |
| `SUAP_SETUP_RELEASES_URL` | base das releases (padrão: `https://github.com/danielslz/suap-setup/releases`); aceita `file://` (espelho interno ou testes) |
| `SUAP_SETUP_LATEST_TAG` | força a "última" tag sem consultar a rede (gancho de teste) |
| `SUAP_SETUP_DRY_RUN=1` | o dispatcher imprime `EXEC: <script> <args>` e sai, sem executar |
### Testes do CLI
| Arquivo | O que testa |
|---|---|
| `tests/unit/test_paths.bats` | resolução de `.env`, estado, versão e precedências |
| `tests/unit/test_dispatcher.bats` | rotas, `revert` com e sem grupo, erros e `SUAP_SETUP_DRY_RUN` |
| `tests/unit/test_release_build.bats` | `scripts/build-release.sh` (conteúdo, exclusões, reprodutibilidade, SHA256SUMS) |
| `tests/unit/test_install.bats` | `install.sh` com prefixos temporários (nunca toca `/etc`, `/opt` ou `/usr/local`) |
| `tests/unit/test_self_update.bats` | `self-update` (`--check`, `--version`, `--rollback`, checksum inválido, offline, clone) |
| `tests/unit/test_config_migrate.bats` | `config migrate` (cópia, `--dry-run`, não sobrescreve, permissões) |
`tests/test_helper/release-fixture.bash` monta um repositório git temporário para gerar releases `file://`. Testes que chamam `install.sh` precisam passar `--config-dir`, `--state-dir` e `--completion-dir` temporários.
---

## Ambiente de Desenvolvimento Nativo

**Arquivos:** `deb/suap-dev.sh`, `rpm/suap-dev.sh`, `arch/suap-dev.sh`, `macos/suap-dev.sh`

Configura um ambiente completo de desenvolvimento local com todas as dependências
necessárias para compilar e executar o SUAP.

### Pré-requisitos

- Acesso à internet
- Permissões de sudo (para instalar pacotes do sistema)
- URL do repositório Git do SUAP
- `.env` configurado (gerado pelo wrapper na primeira execução)

### Etapas Passo a Passo

#### Etapa 1 — Carregamento de Configuração

```
1. Source lib/common.sh
2. require_env_file() → verifica se .env existe (exit 1 se não)
3. load_env_file() → carrega variáveis centralizadas
4. Define valores padrão de desenvolvimento:
   - BASE_DIR = $HOME/Projetos
   - SUAP_DIR = $BASE_DIR/suap
   - VENV_DIR = $SUAP_DIR/.venv
   - PYTHON_VERSION = 3.12
5. resolve_git_url() → garante SUAP_GIT_URL disponível
```

#### Etapa 2 — Instalação de Dependências do Sistema

O script verifica se TODOS os pacotes estão instalados antes de executar o
gerenciador de pacotes. Se ao menos um pacote estiver faltando, instala todos.

**Pacotes instalados (Debian/Ubuntu via apt):**

| Categoria | Pacotes |
|-----------|---------|
| Compilação e utilitários | `locales`, `vim`, `git`, `build-essential`, `openssl`, `curl`, `wget`, `libpq-dev`, `tmpreaper`, `swig` |
| LDAP | `libldap2-dev`, `libsasl2-dev` |
| Pillow (imagens) | `libjpeg-dev`, `libpng-dev`, `zlib1g-dev`, `libfreetype6-dev` |
| PyMSSQL | `freetds-dev` |
| lxml (XML/HTML) | `libxml2-dev`, `libxslt1-dev`, `libxmlsec1-dev` |
| WeasyPrint (PDF) | `libcairo2-dev`, `libpango1.0-dev`, `libffi-dev` |
| PDF tools | `poppler-utils`, `qpdf`, `ghostscript`, `mupdf-tools` |
| wkhtmltopdf (runtime) | `fontconfig`, `libxrender1`, `libxext6`, `libx11-6` |
| Python headers | `python3-dev` |

**Pacotes equivalentes (Fedora/RHEL/Alma/Rocky via dnf):**

| Categoria | Pacotes |
|-----------|---------|
| Compilação e utilitários | `vim`, `git`, `gcc`, `gcc-c++`, `make`, `openssl-devel`, `curl`, `wget`, `libpq-devel`, `swig` |
| LDAP | `openldap-devel` |
| Pillow | `libjpeg-turbo-devel`, `libpng-devel`, `zlib-devel`, `freetype-devel` |
| PyMSSQL | `freetds-devel` |
| lxml | `libxml2-devel`, `libxslt-devel`, `xmlsec1-devel` |
| WeasyPrint | `cairo-devel`, `pango-devel`, `gdk-pixbuf2-devel`, `libffi-devel` |
| PDF tools | `poppler-utils`, `qpdf`, `ghostscript`, `mupdf` |
| wkhtmltopdf (runtime) | `fontconfig`, `libXrender`, `libXext`, `libX11` |
| Python headers | `python3-devel` |

**Pacotes equivalentes (Arch Linux via pacman):**

| Categoria | Pacotes |
|-----------|---------|
| Compilação | `base-devel`, `git`, `openssl`, `curl`, `wget`, `postgresql-libs`, `swig` |
| LDAP | `libldap` |
| Pillow | `libjpeg-turbo`, `libpng`, `zlib`, `freetype2` |
| PyMSSQL | `freetds` |
| lxml | `libxml2`, `libxslt`, `xmlsec` |
| WeasyPrint | `cairo`, `pango`, `gdk-pixbuf2`, `libffi` |
| PDF tools | `poppler`, `qpdf`, `ghostscript`, `mupdf-tools` |
| wkhtmltopdf (runtime) | `fontconfig`, `libxrender`, `libxext`, `libx11` |
| Python | `python` |

**Pacotes equivalentes (macOS via Homebrew):**

| Categoria | Pacotes |
|-----------|---------|
| Compilação | `openssl`, `curl`, `wget`, `libpq`, `swig` |
| LDAP | `openldap` |
| Pillow | `jpeg`, `libpng`, `zlib`, `freetype` |
| PyMSSQL | `freetds` |
| lxml | `libxml2`, `libxslt`, `xmlsec1` |
| WeasyPrint | `cairo`, `pango`, `gdk-pixbuf`, `libffi` |
| PDF tools | `poppler`, `qpdf`, `ghostscript`, `mupdf` |

> **Nota (wkhtmltopdf):** o `wkhtmltopdf` foi removido dos repositórios das
> distribuições (ex.: Debian trixie) e o projeto upstream está arquivado. Como o
> código do SUAP ainda depende dele, os scripts instalam o **binário estático
> `linux-generic` (versão 0.12.4)** publicado nos releases oficiais do GitHub —
> a mesma abordagem da imagem oficial do `suap-pdf`. A instalação é feita pela
> função `install_wkhtmltopdf()` em `lib/common.sh`, que baixa o tarball, coloca
> os binários em `/usr/local/bin` e atualiza o cache de fontes (`fc-cache`). Por
> isso, `wkhtmltopdf` não aparece mais nas listas de pacotes do gerenciador; o que
> consta é apenas o conjunto de bibliotecas de runtime que o binário exige
> (`fontconfig`, `libXrender`, `libXext`, `libX11`). É idempotente: se já houver um
> `wkhtmltopdf` no `PATH`, a etapa é pulada.

> **Nota (macOS/PDF):** no macOS o `wkhtmltopdf` não é instalado (foi descontinuado
> upstream e desabilitado no Homebrew em dezembro de 2024, e não há binário estático
> para macOS nessa release). As ferramentas de PDF no ambiente de desenvolvimento
> macOS são `qpdf`, `ghostscript` e `mupdf` (o pacote é `mupdf`, não `mupdf-tools`
> como nas distribuições Linux).

> **Comportamento em caso de falha:** Se o gerenciador de pacotes retorna erro
> (exit code ≠ 0), o script exibe `msg_error` e encerra com exit 1 imediatamente.

#### Locale e Timezone (interativo)

Tanto os scripts de **desenvolvimento** quanto os de **produção** configuram
locale e timezone de forma **interativa**, pela função compartilhada
`ensure_locale_timezone()` em `lib/common.sh`.

**Padrões do SUAP** (configuráveis via `.env`, com fallback):

- Locale: `SUAP_LOCALE` (padrão `pt_BR.UTF-8`)
- Timezone: `SUAP_TIMEZONE` (padrão `America/Fortaleza`, UTC-3)

**Algoritmo:**

```
1. Detectar o locale atual (LANG) e o timezone atual do sistema
2. SE o valor atual já é igual ao padrão → msg_skip (não pergunta)
3. SENÃO → exibir o valor atual e o padrão, e perguntar se deseja ajustar
   (resposta padrão ao pressionar Enter = SIM, pois o SUAP depende de pt_BR
    para formatação de datas/moeda)
4. SE o usuário confirmar → aplicar o padrão conforme a plataforma
   SENÃO → preservar o valor atual (msg_skip)
```

**Aplicação por plataforma:**

| Plataforma | Locale | Timezone |
|------------|--------|----------|
| Debian/Ubuntu | `locale-gen` + `update-locale LANG=...` | `timedatectl set-timezone` |
| Fedora/RHEL/Alma/Rocky | `glibc-langpack-pt` + `localectl set-locale` | `timedatectl set-timezone` |
| Arch Linux | habilita em `/etc/locale.gen` + `locale-gen` + `localectl set-locale` | `timedatectl set-timezone` |
| macOS | não se aplica (locale) | `systemsetup -settimezone` |

**Idempotência:** se locale e timezone já estão no padrão, a etapa é pulada sem
perguntar nada ao usuário.

#### Etapa 5 — Instalação do UV

[UV](https://docs.astral.sh/uv/) é um gerenciador de pacotes Python ultrarrápido
(substituto do pip/pip-tools/virtualenv).

**Algoritmo de detecção:**

```
1. Verificar se `uv` está no PATH → pular
2. Verificar ~/.cargo/bin/uv → adicionar ao PATH
3. Verificar ~/.local/bin/uv → adicionar ao PATH
4. Nenhum encontrado → baixar de https://astral.sh/uv/install.sh
5. Adicionar auto-completar ao .bashrc (se não existir)
```

#### Etapa 6 — Clone/Pull do Repositório SUAP

| Cenário | Ação |
|---------|------|
| Diretório não existe | `mkdir -p $BASE_DIR && git clone $SUAP_GIT_URL suap` |
| Diretório já tem .git | `git checkout master && git pull` |

#### Etapa 7 — Geração de Arquivos de Configuração

O SUAP possui arquivos sample que servem de template:

| Arquivo destino | Arquivo fonte | Condição |
|-----------------|---------------|----------|
| `suap/settings.py` | `suap/settings_sample.py` | Só copia se não existir |
| `.env` (do SUAP) | `.env.dev.sample` | Só copia se não existir |

> **Importante:** Arquivos existentes NUNCA são sobrescritos. Isso preserva
> configurações customizadas pelo desenvolvedor.

#### Etapa 8 — Instalação do Python via UV

```bash
# Verifica se a versão está instalada
uv python list --only-installed | grep "3.12"

# Se não estiver, instala
uv python install 3.12
```

#### Etapa 9 — Criação do Virtualenv

```bash
# Só cria se o diretório .venv não existir
cd $SUAP_DIR
uv venv --python 3.12
```

#### Etapa 10 — Instalação de Dependências Python

O script detecta automaticamente o formato de gerenciamento de dependências:

| Cenário | Comando |
|---------|---------|
| `pyproject.toml` existe | `uv sync --group dev` |
| `requirements/` existe | `uv pip install -r requirements/development.txt` |
| Nenhum encontrado | exit 1 com erro |

> **Comportamento em caso de falha:** Se `uv sync` ou `uv pip install` retorna
> erro, o script encerra imediatamente com exit 1.

#### Etapa 11 — Mensagem Final

Exibe próximos passos para o desenvolvedor:

```
1. Recarregar bashrc:           source ~/.bashrc
2. Editar variáveis de ambiente: nano $SUAP_DIR/.env
3. Acessar o diretório:         cd $SUAP_DIR
4. Rodar servidor dev:          uv run python manage.py runserver 0.0.0.0:8000
```

---

## Ambiente de Produção Nativo

**Arquivos:** `deb/suap-prod.sh`, `rpm/suap-prod.sh`, `arch/suap-prod.sh`

Configura um servidor de produção completo com Gunicorn, Celery e Supervisor.

> **macOS não suporta ambiente de produção.** Opções de produção nativa são
> automaticamente ocultas no menu quando executado no macOS.

### Pré-requisitos

- Acesso root (o script usa `exec sudo` se necessário, preservando os argumentos)
- Acesso à internet
- `.env` configurado com variáveis de produção

### Etapas Passo a Passo

#### Etapa 1 — Validação de Root

```bash
if [ "$EUID" -ne 0 ]; then
  exec sudo bash "$0" "$@"  # Re-executa como root
fi
```

Se o script não está rodando como root, ele se re-executa com `sudo` automaticamente.

#### Etapa 2 — Instalação de Dependências do Sistema

**Pacotes de produção adicionais (além dos de desenvolvimento):**

| Categoria | Pacotes (Debian) | Pacotes (RPM) | Pacotes (Arch) |
|-----------|-----------------|---------------|----------------|
| Servidor WSGI | — (instalado via pip) | — | — |
| Processos | `supervisor` | `supervisor` | `supervisor` |
| Agendamento | `cron` | `cronie` | `cronie` |
| Sincronização de tempo | `ntpdate` | `chrony` | `chrony` |
| Python runtime | `python3-dev`, `python3-venv`, `python3-pip` | `python3-devel`, `python3` | `python` |
| Magic (tipo de arquivo) | `libmagic1` | `file-libs` | `file` |

> **Nota (PDF):** As ferramentas de PDF de pacote (`qpdf`, `ghostscript`,
> `mupdf-tools`/`mupdf`) também são instaladas no ambiente de desenvolvimento (ver
> seção anterior), portanto não constam como pacotes exclusivos de produção. O
> `wkhtmltopdf` é instalado via binário estático pela função `install_wkhtmltopdf()`
> (ver nota na seção de desenvolvimento), tanto em dev quanto em produção.

#### Etapa 3 — Configuração de Locale e Timezone

Igual ao fluxo de desenvolvimento: a produção usa a mesma função compartilhada
`ensure_locale_timezone()` (ver "Locale e Timezone (interativo)" na seção de
desenvolvimento). A configuração é interativa — se o locale/timezone atuais já
coincidem com o padrão do SUAP (`pt_BR.UTF-8` / `America/Fortaleza`), a etapa é
pulada; caso contrário, o operador é perguntado se deseja ajustar (resposta
padrão = sim).

#### Etapa 4 — Clone do Código SUAP

| Cenário | Ação |
|---------|------|
| Primeiro deploy | `git clone --depth 1 $SUAP_GIT_URL` (clone raso = mais rápido) |
| Atualização | `git checkout master && git pull` |

> O flag `--depth 1` economiza banda e espaço em disco — em produção o histórico
> completo não é necessário.

#### Etapa 5 — Geração de Configurações

Mesmo comportamento do ambiente de desenvolvimento: copia samples apenas se
os arquivos destino não existem. Adicionalmente:

```bash
# Copia .env centralizado para BASE_DIR (usado pelos runners do Supervisor)
cp "${SUAP_SETUP_ENV_FILE}" "${BASE_DIR}/.env"
```

#### Etapa 6 — Criação de Virtualenv e Instalação de Dependências

Em produção, o virtualenv é criado com UV (assim como em dev) mas em um diretório
separado (`/opt/venv` por padrão):

```bash
# Criar virtualenv
uv venv --python 3.12 /opt/venv

# Instalar dependências (com UV_PROJECT_ENVIRONMENT apontando para o venv externo)
export UV_PROJECT_ENVIRONMENT="/opt/venv"
uv sync --group prod
# ou
uv pip install --python /opt/venv/bin/python -r requirements/production.txt
```

Após a instalação de dependências:

```bash
# Coletar arquivos estáticos para o diretório de deploy
/opt/venv/bin/python manage.py collectstatic --noinput
```

#### Etapa 7 — Configuração do Supervisor

O script apresenta um menu interativo:

```
Qual serviço você deseja configurar no Supervisor?
1) SUAP (servidor web)
2) Celery (processamento de tarefas assíncronas)
3) Ambos (SUAP + Celery)
```

**Arquivos copiados por opção:**

| Opção | Arquivos .conf | Runners (.sh) |
|-------|---------------|---------------|
| 1 — SUAP | `suap.conf` | `run_suap.sh` |
| 2 — Celery | `celery_worker.conf`, `celery_beat.conf`, `celery_flower.conf` | `run_celery_worker.sh`, `run_celery_beat.sh`, `run_celery_flower.sh` |
| 3 — Ambos | Todos acima | Todos acima |

**Destino dos arquivos por distribuição:**

| Distribuição | Diretório de configuração | Serviço |
|-------------|--------------------------|---------|
| Debian/Ubuntu | `/etc/supervisor/conf.d/` | `supervisor` |
| Fedora/RHEL/Alma/Rocky | `/etc/supervisord.d/` | `supervisord` |
| Arch Linux | `/etc/supervisor.d/` | `supervisord` |

**Pós-cópia:**

1. `chmod +x` em todos os runners
2. Ajuste de paths nos `.conf` para refletir `BASE_DIR` real
3. `supervisorctl reread && supervisorctl update` (SOMENTE se arquivos foram copiados)

> **Idempotência do Supervisor:** Se nenhum arquivo foi copiado (tudo já estava
> no lugar), o `supervisorctl reread/update` é pulado com `msg_skip`.

#### Etapa 8 — Garantia de UID/GID www-data

```bash
ensure_www_data_uid_gid()
```

Garante que o usuário `www-data` possui UID 33 e GID 33, necessários para
compatibilidade com volumes Docker do suap_deploy. Se o UID/GID estiver
incorreto, a função corrige e atualiza a propriedade dos arquivos existentes.
No macOS, a etapa é pulada automaticamente.

> **Exit 1 em conflito:** Se outro usuário/grupo já ocupa UID/GID 33, o script
> encerra com erro informando o conflito.

#### Etapa 9 — Ajuste de Permissões

```bash
chown -R www-data:www-data $SUAP_DIR
chown -R www-data:www-data $BASE_DIR/logs
chown -R www-data:www-data $VENV_DIR
```

Garante que o Supervisor (que executa como `www-data`) tenha acesso a todos os
diretórios necessários.

#### Etapa 10 — Mensagem Final

Exibe comandos de gerenciamento conforme a opção escolhida:

```bash
# SUAP
supervisorctl start suap

# Celery
supervisorctl start celery-worker celery-beat celery-flower

# Todos
supervisorctl start all
```

---

## Atualização de Produção Nativa

**Arquivos:** `deb/suap-update.sh`, `rpm/suap-update.sh`, `arch/suap-update.sh` (wrappers), `lib/update-common.sh` (implementação), `lib/vm-common.sh`

Automatiza o processo de atualização do SUAP em servidores de produção, incluindo
parada de serviços, atualização de código e dependências, execução opcional de
comandos Django e reinício dos serviços.

> **macOS não suporta ambiente de produção.** Scripts de atualização existem
> apenas para Debian, RPM e Arch.

### Pré-requisitos

- Acesso root (o script usa `exec sudo` se necessário)
- `.env` configurado com variáveis de produção (BASE_DIR, SUAP_DIR, VENV_DIR)
- Ambiente de produção já instalado via `suap-prod.sh` ou adotado com `suap-setup host adopt` (em VMs existentes, `suap-setup configure --detect` monta o `.env`)
- pip/virtualenv (padrão) ou UV (somente com `SUAP_PYTHON_PKG=uv` ou venv criado pelo uv; detecta em `~/.cargo/bin`, `~/.local/bin`, `/root/.cargo/bin`, `/root/.local/bin`)

### Etapas Passo a Passo

#### Etapa 1 — Carregamento de Configuração

```
1. Source lib/common.sh
2. require_env_file() → verifica se .env existe (exit 1 se não)
3. load_env_file() → carrega variáveis centralizadas
4. Define valores padrão de produção:
   - BASE_DIR = /opt
   - SUAP_DIR = $BASE_DIR/suap
   - VENV_DIR = $BASE_DIR/venv
5. Define DISTRO_TYPE="deb" (ou "rpm"/"arch" conforme o script)
```

#### Etapa 2 — Validação de Root

```bash
if [ "$EUID" -ne 0 ]; then
  exec sudo bash "$0" "$@"  # Re-executa como root
fi
```

#### Etapa 3 — Validações antes de tocar em qualquer serviço
- Papel (`SUAP_NODE_ROLE`) válido; `nginx` e `redis` não têm update (o script orienta o `doctor`).
- `SUAP_DIR` existe; o gerenciador Python é identificado (`SUAP_PYTHON_PKG` ou detecção pelo venv).
- Com pip: existe grupo no `pyproject.toml` (e o pip do venv é >= 25.1) ou um arquivo de requisitos; senão o script sai com erro **antes** de parar serviços.
- Com `--rollback`: restaura o commit salvo e encerra (veja abaixo).
- Escolhas de `migrate`, `collectstatic` e `sync_permissions` (flag > `SUAP_UPDATE_*` > pergunta; no papel `celery` não se aplicam).
- Sem `--dry-run`: se `SUAP_GIT_SSH_KEY` estiver definido, inicia um `ssh-agent` temporário e `ssh-add` pede a senha da chave (encerrado ao sair).

#### Etapa 4 — Parada de Serviços
Grava o commit atual (`update-rollback` no diretório de estado), registra os PIDs dos programas do papel e de todos os descendentes, e para os programas (`supervisorctl stop <programas>`; sem papel, `stop all`). **Depois espera esses PIDs terminarem** (`SUAP_UPDATE_STOP_TIMEOUT`, padrão 900 s) antes de mexer no código. Isso é necessário porque o Supervisor devolve o controle assim que o processo principal para: depois de `stopwaitsecs` ele envia SIGKILL ao principal (10 s por padrão no `suap`, 600 s no worker), mas workers filhos do gunicorn ou do Celery continuam terminando a requisição ou a tarefa em andamento e ainda seguram a porta 8000 ou o código antigo; subir o serviço de novo nesse momento falharia (porta em uso) ou misturaria versões. Se o tempo esgotar, o update sai com erro, deixa os serviços parados e **não altera o código**; depois que os processos terminarem, basta rodar o update de novo. Em `--dry-run` só informa. O mesmo vale para o `--rollback`.

#### Etapa 4.5 — Já atualizado?
Antes de parar qualquer serviço (sem `--dry-run`), o update faz `git fetch --tags`; se falhar, sai com erro sem tocar em nada. Se `HEAD` já é o commit do upstream (`git rev-list --count HEAD..@{u}` = 0), ou o commit de `--ref`, imprime "O código já está atualizado" e **encerra com sucesso**, sem reiniciar serviços. `--force` pula essa checagem. Em `--dry-run` a checagem usa só as referências já buscadas.

#### Etapa 5 — Atualização do Código-fonte
`git pull`, ou `git fetch --tags` + `git checkout <ref>` com `--ref`. Em `--dry-run` só mostra o comando e os commits já buscados.
> **Rollback em falha:** falha em `git fetch`/`checkout`/`pull` restaura o commit anterior, reinicia os programas e sai com exit 1.

#### Etapa 6 — Atualização de Dependências Python
| Gerenciador | Cenário | Comando |
|-------------|---------|---------|
| pip (padrão) | `pyproject.toml` com o grupo (`SUAP_PIP_GROUP`, padrão `prod`) | `cd ${SUAP_DIR} && ${VENV_DIR}/bin/python -m pip install . --group prod` (pip >= 25.1) |
| pip | arquivo de requisitos (`SUAP_REQUIREMENTS_FILE`, `requirements/production.txt`, `prod.txt` ou `requirements.txt`) | `${VENV_DIR}/bin/python -m pip install -r <arquivo>` |
| uv (só com `SUAP_PYTHON_PKG=uv` ou venv criado pelo uv) | `pyproject.toml` | `UV_PROJECT_ENVIRONMENT=${VENV_DIR} uv sync --group prod` |
| uv | sem `pyproject.toml` | `uv pip install --python ${VENV_DIR}/bin/python -r <arquivo>` |

O `uv` é procurado no PATH, em `~/.cargo/bin`, `~/.local/bin`, `/root/.cargo/bin` e `/root/.local/bin`.
> **Rollback em falha:** se a instalação falha, o código volta ao commit anterior e os programas são reiniciados.

#### Hook pós-código (`SUAP_UPDATE_POST_CODE_HOOK`)
Executado logo depois do `git pull` e da instalação das dependências, antes de migrate/collectstatic, em qualquer papel. Mesmas garantias do hook pós-collectstatic (validado antes de parar serviços, roda no `SUAP_DIR`, recebe `SUAP_UPDATE_ROLE`, `SUAP_UPDATE_OLD_COMMIT` e `SUAP_UPDATE_NEW_COMMIT`, falha segue a regra do migrate, `--no-hooks`). Exemplo de uso: gravar a tag mais recente em um arquivo de versão do ambiente (valores fictícios):
```bash
#!/bin/bash
set -euo pipefail
cd "${SUAP_DIR}"
git describe --tags --abbrev=0 > versao.txt
chown www-data:www-data versao.txt
```

#### Etapa 7 — Migrate, Collectstatic, Hook e Sync Permissions
`migrate` e `sync_permissions` só no papel `app` (ou sem papel). `collectstatic` roda em `app` (padrão sim) e também em `celery` (padrão **não**; relatórios em PDF gerados pelo worker precisam dos estáticos, então ative com `SUAP_UPDATE_COLLECTSTATIC=yes` ou `--collectstatic`). Padrões em `app`: collectstatic = sim; **migrate = não** (só com `--migrate` ou `SUAP_UPDATE_MIGRATE=yes` no `.env`, o que permite deixar uma VM `app` sempre aplicando as migrations e as demais nunca) e sync_permissions = não.
- Falha no `migrate` ou no `collectstatic`: com `--yes` aborta (restaura o código e reinicia); sem `--yes` pergunta se continua.
- **Hook pós-collectstatic:** se `SUAP_UPDATE_POST_COLLECTSTATIC_HOOK` apontar para um arquivo, ele é executado logo depois de um collectstatic bem-sucedido, dentro de `SUAP_DIR`, com as variáveis do `.env` mais `SUAP_UPDATE_ROLE`, `SUAP_UPDATE_OLD_COMMIT` e `SUAP_UPDATE_NEW_COMMIT`. Serve para passos específicos do ambiente que não fazem parte do SUAP, como copiar os estáticos para um bucket S3. Como roda como root, é validado **antes de parar qualquer serviço**: precisa existir, ser executável, não ser gravável por grupo/outros e pertencer ao root. Falha do hook segue a regra do migrate. Não roda se o collectstatic foi pulado, nem com `--no-hooks`; em `--dry-run` só é mostrado. Exemplo (valores fictícios):
```bash
#!/bin/bash
set -euo pipefail
cd "${SUAP_DIR}/static"
aws s3 sync . s3://bucket-exemplo-estaticos/
```

#### Etapa 8 — Garantia de UID/GID www-data e permissões
`ensure_www_data_uid_gid` e `chown -R www-data:www-data` em `${SUAP_DIR}`, `${BASE_DIR}/logs` e `${VENV_DIR}`.

#### Etapa 9 — Reinício, status e doctor
O `celery_flower` não carrega o código do SUAP e, por isso, **não é parado nem reiniciado** por padrão. A assinatura das dependências que ele usa (flower, celery, kombu, tornado, redis, billiard, vine, humanize, prometheus-client; lida com `pip list`) é comparada antes e depois da instalação: se mudou, o update reinicia só o Flower no final. `--restart-flower` ou `SUAP_UPDATE_RESTART_FLOWER=yes` o incluem sempre na parada e no início.
`supervisorctl start <programas>` e `supervisorctl status`; lista os commits aplicados (`git log OLD..HEAD`) e executa `lib/cmd-doctor.sh --no-fetch` (pule com `--no-doctor`). O resumo indica como voltar: `suap-setup host update --rollback`.

### Implementação compartilhada, papéis e rollback
Os três `suap-update.sh` são wrappers finos: definem `DISTRO_TYPE` e chamam `suap_update_main` de `lib/update-common.sh`. A atualização descrita nas etapas acima passou a ter:
- **Flags** `--yes`, `--migrate|--no-migrate`, `--collectstatic|--no-collectstatic`, `--sync-permissions|--no-sync-permissions`, `--ref`, `--rollback`, `--dry-run`, `--no-doctor`. Cada etapa opcional resolve: flag > `SUAP_UPDATE_MIGRATE|COLLECTSTATIC|SYNC_PERMISSIONS` > pergunta.
- **Gerenciador Python:** `SUAP_PYTHON_PKG` (`pip` ou `uv`); com pip, `pip install . --group <SUAP_PIP_GROUP, padrão prod>` quando o `pyproject.toml` declara o grupo (pip >= 25.1), senão `-r` no arquivo de requisitos (`SUAP_REQUIREMENTS_FILE` ou `requirements/production.txt`, `prod.txt`, `requirements.txt`); sem a variável, detecta pelo venv (pip por padrão). Nunca troca o gerenciador sozinho.
- **Papel (`SUAP_NODE_ROLE`):** define os programas do Supervisor afetados (`suap_role_programs` em `lib/vm-common.sh`); só `app` roda `migrate` e `collectstatic`. Sem papel, o comportamento anterior (`stop all`/`start all`) é mantido.
- **Rollback:** o commit anterior é gravado no diretório de estado antes da atualização; falha em `git pull`/dependências restaura o código e religa os serviços; `--rollback` restaura o commit salvo.
- **Pós-atualização:** `git log` do intervalo e execução do `doctor`.

### Diferenças entre Distribuições

| Aspecto | Debian | RPM | Arch |
|---------|--------|-----|------|
| DISTRO_TYPE | `deb` | `rpm` | `arch` |
| Serviço Supervisor | `supervisor` | `supervisord` | `supervisord` |
| Restante do fluxo | Idêntico | Idêntico | Idêntico |

---

## Gerenciamento de VMs existentes: `doctor`, `configure` e `host adopt`
**Arquivos:** `lib/cmd-doctor.sh`, `lib/cmd-configure.sh`, `lib/cmd-adopt.sh`, `lib/vm-common.sh`, `lib/vm-detect.sh`, `lib/update-common.sh`

### Variáveis do `.env`
| Variável | Significado |
|---|---|
| `SUAP_NODE_ROLE` | Papel da VM: `app`, `celery`, `app+celery`, `nginx` ou `redis` |
| `SUAP_NODE_MODE` | `native` (Supervisor) ou `docker` |
| `SUAP_PYTHON_PKG` | `pip` ou `uv` (padrão: o detectado no venv) |
| `SUAP_UPDATE_MIGRATE`, `SUAP_UPDATE_COLLECTSTATIC`, `SUAP_UPDATE_SYNC_PERMISSIONS` | Padrões das etapas opcionais do update (no papel `celery` só o collectstatic existe; padrão `no`) |
| `SUAP_UPDATE_POST_COLLECTSTATIC_HOOK` | Script executado depois do collectstatic (ver "Hook pós-collectstatic") |
| `SUAP_UPDATE_POST_CODE_HOOK` | Script executado depois do código e das dependências, antes de migrate/collectstatic, em qualquer papel (ver "Hook pós-código") |
| `SUAP_UPDATE_STOP_TIMEOUT` | Segundos que o update espera os processos antigos terminarem após parar os serviços (padrão 900) |
| `SUAP_UPDATE_RESTART_FLOWER` | `yes` reinicia o `celery_flower` em toda atualização |
| `SUAP_GIT_SSH_KEY` | Caminho da chave SSH do git. Com senha: o update inicia um `ssh-agent` temporário e `ssh-add` pede a senha uma vez no terminal; a senha nunca é gravada. O doctor nunca pergunta (BatchMode), salvo com `--ask-key` |
| `CELERY_MAX_MEMORY_PER_CHILD`, `CELERY_MAX_TASKS_PER_CHILD`, `CELERY_EXTRA_ARGS` | Opcionais do `run_celery_worker.sh`: `--max-memory-per-child` (KiB), `--max-tasks-per-child` e argumentos livres. Só entram na linha do celery se definidos; o `configure --detect` lê os valores dos runners existentes |
| `SUAP_PIP_GROUP` | Grupo de `[dependency-groups]` usado em `pip install . --group` (padrão `prod`) |
| `SUAP_SUPERVISOR_CONF_DIR` | Sobrescreve o diretório de `.conf` do Supervisor (testes e layouts atípicos) |
| `SUAP_DETECT_ROOT` | Prefixo de raiz usado pela detecção (testes) |

### `doctor`
Somente leitura; imprime `[OK]`, `[WARN]` ou `[FAIL]` e sai com código 1 se houver ao menos um FAIL. O único efeito colateral é o `git fetch` (desligável com `--no-fetch`), executado sem prompt (BatchMode); com `--ask-key` e `SUAP_GIT_SSH_KEY`, pede a senha da chave por um `ssh-agent` temporário. Verificações:
- **Comuns:** distro, `.env` legível, caminhos, `SUAP_DIR` como repositório git, branch, commits atrás do remoto, venv e versão do Python (pip ou uv, sem exigir uv), dono `www-data`, UID/GID 33, `settings.py` e `.env` do SUAP, `wkhtmltopdf`.
- **app:** programa `suap` RUNNING, `run_suap.sh` executável, gunicorn na porta 8000 e, com `--check-db`, `manage.py migrate --check` (acesso ao banco e migrations pendentes; executa o Django em modo somente leitura, com limite de 120 s).
- **celery:** `celery` no venv e pacote `flower` importável (Flower é o subcomando `celery flower`, não um executável); `celery_worker`, `celery_beat` e `celery_flower` RUNNING, Flower sem `admin:admin`, Redis com AUTH (`redis://:SENHA@host`).
- **nginx:** `nginx -t`, upstreams e resposta dos nós.
- **redis:** resposta, senha e endereço de escuta.
- **Processo desatualizado:** para cada programa `RUNNING`, avisa se o `run_*.sh` (ou o `${BASE_DIR}/.env`, quando o runner o lê) foi modificado depois do início do processo, e sugere `supervisorctl restart <programa>`. Compara só datas (início do processo via `ps -o etimes` contra o mtime dos arquivos), porque o `/proc/<pid>/environ` não é confiável: o Celery sobrescreve o título do processo (`setproctitle`).
- **Adoção:** diff entre `.conf`/`run_*.sh` instalados e os do projeto; detecção de gunicorn/celery sob systemd.
- **docker:** encaminha para `suap-setup deploy check`.

### `configure`
Assistente reexecutável. Valor padrão de cada pergunta: `.env` atual > detectado > padrão interno. `--detect` lê, sem alterar, as configurações do Supervisor, os `run_*.sh`, o Nginx, o Redis, units do systemd e o `.env`/`settings.py` do SUAP (`lib/vm-detect.sh`), indicando a origem de cada valor. `--yes` aceita os padrões, `--dry-run` mostra o resultado sem gravar. Segredos são mascarados (`mask_secret`, `mask_url`). Nos runners do Flower, também são detectados o broker e a senha em padrões `VAR=${VAR:-"valor"}` (ex.: `FLOWER_BASIC_AUTH=${CELERY_FLOWER_AUTH:-"..."}`).

### `host adopt`
Instala apenas os `.conf` e `run_*.sh` dos programas do papel, copia o `.env` central para `${BASE_DIR}/.env` e executa `supervisorctl reread/update` só se algum `.conf` mudou. Arquivos diferentes vão para `<estado>/adopt-backups/<data>/`; reexecutar sem diferenças não cria backup nem chama o Supervisor. O `.env` copiado fica `root:<grupo do usuário do Supervisor>` com modo 640, porque os runners rodam como esse usuário (ex.: `www-data`) e, se não conseguirem ler o arquivo, usam só os valores padrão; sem usuário identificado ou sem permissão para `chown`, permanece 600 e o adopt avisa. O `doctor` avisa quando o `.env` dos runners não é legível por esse usuário. Não instala pacotes e não toca no código nem no venv. `--only P,...` limita a adoção aos programas indicados (precisam pertencer ao papel; os demais ficam como estão) e `--no-env` não copia o `.env` para `${BASE_DIR}/.env`. Roda o `doctor` antes e depois (`--no-doctor` pula; em `--dry-run` roda só antes, pois nada muda).

### Testes
`tests/unit/test_doctor.bats`, `test_configure.bats`, `test_adopt.bats`, `test_update.bats`, `test_vm_common.bats`, `test_vm_detect.bats`, `tests/smoke/test_doctor.bats`, `test_adopt.bats`, `test_update_wrappers.bats` e fixtures fictícias em `tests/fixtures/`. Usam stubs de `supervisorctl`, `git` e rede.

---

## Instalação de Redis

**Arquivos:** `deb/install-redis.sh`, `rpm/install-redis.sh`, `arch/install-redis.sh`

### O que é instalado

O [Redis](https://redis.io/) é um banco de dados em memória usado pelo SUAP como:
- Cache de sessões e dados
- Broker de mensagens para o Celery
- Backend de resultados do Celery

### Etapas

```
1. Source lib/common.sh
2. Verificar se pacote Redis já está instalado
   - Debian: pacote "redis-server"
   - RPM: pacote "redis"
   - Arch: pacote "redis"
3. Se não instalado → instalar via gerenciador de pacotes
4. systemctl start redis[-server]
5. systemctl enable redis[-server] (auto-start no boot)
6. Exibir status do serviço
```

**Porta padrão:** 6379

---

## Instalação de Nginx

**Arquivos:** `deb/install-nginx.sh`, `rpm/install-nginx.sh`, `arch/install-nginx.sh`

### O que é instalado

O [Nginx](https://nginx.org/) atua como proxy reverso para a aplicação SUAP,
servindo arquivos estáticos e de mídia diretamente e encaminhando requisições
dinâmicas para o Gunicorn.

### Etapas

```
1. Source lib/common.sh
2. Verificar se Nginx já está instalado
3. Se não → instalar via gerenciador de pacotes
4. systemctl start nginx
5. systemctl enable nginx
6. Copiar configuração do SUAP para o local correto:
   - Debian: /etc/nginx/sites-available/suap + link em sites-enabled
   - RPM/Arch: /etc/nginx/conf.d/suap.conf
7. [Debian only] Remover /etc/nginx/sites-enabled/default
   (SOMENTE após configuração do SUAP ser copiada com sucesso)
8. nginx -t (testar configuração)
9. systemctl reload nginx
```

> **Remoção condicional do default:** No Debian, o link `sites-enabled/default`
> só é removido APÓS a configuração do SUAP ter sido instalada E o link em
> `sites-enabled/suap` criado com sucesso. Se a cópia foi pulada por idempotência,
> o default NÃO é removido.

---

## Instalação de PostgreSQL

**Arquivos:** `deb/install-postgres.sh`

### O que é instalado

O [PostgreSQL](https://www.postgresql.org/) é o banco de dados relacional utilizado
pelo SUAP para persistência de dados. O script instala a partir do repositório
oficial PGDG (PostgreSQL Global Development Group), garantindo acesso à versão
mais recente.

### Variável de configuração

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `POSTGRES_VERSION` | String | `16` | Versão do PostgreSQL a instalar |

A variável pode ser definida no `.env` ou será utilizado o valor padrão `16`.

### Etapas

```
1. Source lib/common.sh
2. Carregar .env (se disponível) para obter POSTGRES_VERSION
3. Elevar para root via exec sudo (se necessário)
4. Verificar se PostgreSQL já está instalado e em execução
   - Se psql existe E serviço está ativo → pular com msg_skip
5. Adicionar repositório oficial PGDG:
   - Instalar dependências (curl, ca-certificates, gnupg, lsb-release)
   - Importar chave GPG do PostgreSQL (ACCC4CF8)
   - Adicionar fonte APT: apt.postgresql.org/pub/repos/apt
6. Instalar pacotes: postgresql-{VERSION}, postgresql-contrib-{VERSION}
7. systemctl enable postgresql
8. systemctl start postgresql
```

**Idempotência:** Se o PostgreSQL já está instalado e rodando, o script exibe
a versão detectada via `msg_skip` e encerra sem modificar o sistema.

**Porta padrão:** 5432

---

## Ambiente Docker — Desenvolvimento

**Arquivos:**
- `docker/dev/docker-setup.sh` — Script de orquestração (delega para suap)

### Visão Geral

O ambiente Docker de desenvolvimento **delega para o `docker-compose.dev.yml` nativo**
do repositório SUAP (suap). Isso garante que:

- Os Dockerfiles utilizados são os mesmos que o CI/CD constrói e publica
- Atualizações de dependências no upstream são automaticamente refletidas
- Todos os serviços auxiliares (minio, pdfprinter, ai) estão disponíveis

### Arquitetura de Delegação

```
suap-setup                          suap (SUAP_DIR)
┌─────────────────────┐             ┌─────────────────────────────────┐
│ docker/dev/         │             │ docker/                         │
│   docker-setup.sh ──┼──delega──▶  │   Dockerfile.base               │
│                     │             │   Dockerfile (multi-target)     │
│                     │             │   docker-compose.dev.yml        │
└─────────────────────┘             └─────────────────────────────────┘
```

### Dockerfile Nativo do SUAP

O SUAP usa dois Dockerfiles com multi-target build:

**`Dockerfile.base`** — Imagem base com dependências do sistema:
- Imagem: `ghcr.io/astral-sh/uv:python3.12-bookworm-slim`
- Instala dependências de compilação e runtime
- Configura locale `pt_BR.UTF-8`
- Instala dependências Python via `uv sync --locked --group prod --no-dev`

**`Dockerfile`** — Targets finais:
- `suap-app` — Produção (gunicorn, collectstatic)
- `suap-dev` — Desenvolvimento (Chrome/ChromeDriver para testes, all groups)

### Docker Compose — Serviços

| Serviço | Imagem | Porta | Descrição |
|---------|--------|-------|-----------|
| `web` | `${SUAP_IMAGE}:dev` | 8000 | Django runserver com hot-reload |
| `celery` | `${SUAP_IMAGE}:dev` | — | Worker Celery com autoreload |
| `celery-beat` | `${SUAP_IMAGE}:dev` | — | Agendador de tarefas |
| `celery-flower` | `${SUAP_IMAGE}:dev` | 5555 | Monitor web do Celery |
| `cron` | `${SUAP_IMAGE}:dev` | — | Tarefas agendadas via crontab |
| `pdfprinter` | `${SUAP_PDF_IMAGE}` | 9000 | Serviço de geração de PDFs |
| `ai` | `${SUAP_AI_IMAGE}` | 7000 | Serviço de IA |
| `minio` | `quay.io/minio/minio` | 9000/9001 | Object storage (S3-compatible) |
| `redis` | `redis:latest` | 6379 | Cache e broker Celery |
| `db` | `postgres:15` | 5432 | Banco de dados PostgreSQL |

### Etapas do Script

```
1. Source lib/common.sh
2. require_env_file() → verifica .env do suap-setup
3. load_env_file() → carrega variáveis
4. check_docker_available() → verifica Docker
5. Verificar/clonar repositório SUAP em SUAP_DIR
6. Verificar existência do docker-compose.dev.yml nativo
7. Gerar .env do SUAP a partir do sample (se necessário)
8. Gerar suap/settings.py a partir do sample (se necessário)
9. Exportar variáveis para o compose (SUAP_IMAGE, CELERY_*, etc.)
10. docker compose -f docker/docker-compose.dev.yml build
11. docker compose -f docker/docker-compose.dev.yml up
12. Exibir URLs de acesso e comandos úteis
```

### Variáveis Necessárias

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `SUAP_DIR` | `$HOME/Projetos/suap` | Caminho do código-fonte |
| `SUAP_GIT_URL` | — | URL do repositório (para clone) |
| `SUAP_IMAGE` | `registry.exemplo.com:5000/org/suap` | Imagem no registry |

### Comandos Úteis

```bash
# Acessar o diretório do SUAP e usar o compose diretamente
cd $SUAP_DIR
docker compose -f docker/docker-compose.dev.yml down
docker compose -f docker/docker-compose.dev.yml logs -f
docker compose -f docker/docker-compose.dev.yml exec web bash
docker compose -f docker/docker-compose.dev.yml exec web python manage.py migrate
```

### Reversão (Docker dev)

**Arquivo:** `docker/dev/docker-setup-revert.sh`

```
1. Carrega .env (se existir); Docker ausente, SUAP_DIR indefinido ou compose ausente: skip
2. Exporta as variáveis exigidas pela interpolação do compose (SUAP_IMAGE etc.)
3. confirm_destructive: volumes (-v) e imagens locais (--rmi local)
4. docker compose -f docker/docker-compose.dev.yml down --remove-orphans [-v] [--rmi local]
5. Preserva SUAP_DIR (.env e settings.py gerados)
```

Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`.

---

## Ambiente Docker — Produção

**Arquivos:**
- `docker/prod/docker-setup.sh` — Script de orquestração (delega para suap_deploy)

### Visão Geral

O ambiente Docker de produção **delega para o projeto `suap_deploy`**, que é o
orquestrador oficial de produção. O suap_deploy:

- Suporta modo "registry" (pull de imagens pré-construídas) e "local" (build a partir do código)
- Usa OWASP ModSecurity CRS como WAF no Nginx
- Suporta resource limits por container
- Controla serviços via COMPOSE_PROFILES no .env
- Inclui serviços auxiliares (pdfprinter, ai, celery-beat, celery-flower)
- Gerencia via Makefile com targets bem definidos

### Arquitetura de Delegação

```
suap-setup                          suap_deploy (SUAP_DEPLOY_DIR)
┌─────────────────────┐             ┌────────────────────────────────────┐
│ docker/prod/        │             │ Makefile                           │
│   docker-setup.sh ──┼──delega──▶  │ docker-compose.yml                 │
│                     │             │ scripts/setup.sh                   │
│                     │             │ nginx/ (OWASP ModSecurity)         │
│                     │             │ src/suap/ (clonado por make setup) │
│                     │             │ deploy/ (backup, media, logs)      │
└─────────────────────┘             └────────────────────────────────────┘
```

### Docker Compose — Serviços de Produção

| Serviço | Imagem | Porta | Profile | Descrição |
|---------|--------|-------|---------|-----------|
| `web` | `${SUAP_IMAGE}` | 8000 (interno) | `default`, `web` | Gunicorn com SUAP |
| `celery` | `${SUAP_IMAGE}` | — | `default`, `celery` | Worker Celery |
| `celery-beat` | `${SUAP_IMAGE}` | — | `celery-beat` | Agendador de tarefas |
| `celery-flower` | `${SUAP_IMAGE}` | 5555 | `celery-flower` | Monitor web |
| `cron` | `${SUAP_IMAGE}` | — | `cron` | Tarefas crontab (legado) |
| `nginx` | `owasp/modsecurity-crs:nginx` | 80, 443, 8080 | `default`, `web` | WAF + proxy reverso |
| `pdfprinter` | `${SUAP_PDF_IMAGE}` | 9000 | `default`, `pdfprinter` | Geração de PDFs |
| `ai` | `${SUAP_AI_IMAGE}` | 7000 | `ai` | Serviço de IA |
| `redis` | `redis:latest` | 6379 | `local-redis` | Só homologação |
| `db` | `postgres:18` | 5432 | `local-db` | Só homologação |

### Menu Interativo

O script apresenta um menu de gerenciamento:

```
1) Fazer pull das imagens e iniciar serviços (modo registry)
2) Fazer build local das imagens e iniciar (modo local)
3) Apenas iniciar serviços (make up)
4) Parar todos os serviços (make down)
5) Reiniciar serviços (make restart)
6) Ver status dos containers
7) Ver logs
8) Acessar shell do container web
9) Executar backup do banco
10) Executar restore do banco
11) Executar setup interativo (make setup)
12) Configurar o papel deste nó (multi-servidor / multi-nó)
13) Verificar a configuração (check)
14) Atualizar: pull/build + restart com drain (update)
15) Aplicar migrações do banco (migrate; mostra o plano antes)
16) Sincronizar permissões (sync_permissions)
17) Copiar a imagem do SUAP para outro nó (image-copy)
18) Subir com a imagem já presente, sem compilar (update --no-build)
19) Limpar arquivos temporários de deploy/media/tmp (clean-tmp)
20) Corrigir o dono de deploy/ (fix-perms)
21) Tirar este nó do balanceador (drain)
22) Devolver este nó ao balanceador (healthy)
0) Sair
```

> Com o stack já no ar (`docker compose ps -q --status running` não vazio), as opções 1 e 2
> executam `make restart` em vez de `make up`, porque o recreate do `up -d` não dispara o drain.

### Etapas do Script

```
1. Source lib/common.sh
2. require_env_file() → verifica .env do suap-setup
3. load_env_file() → carrega variáveis
4. check_docker_available() → verifica Docker
5. Verificar/clonar repositório suap_deploy em SUAP_DEPLOY_DIR
   - Se não existe: git clone (sem submodules)
   - Se já existe: msg_skip (sem atualização automática)
6. Verificar existência do Makefile
7. Garantir que 'make' está instalado:
   - Se ausente: instalar via apt-get (deb), dnf (rpm) ou pacman (arch)
   - Se plataforma desconhecida ou falha na instalação: exit 1
8. Configurar .env do suap_deploy via `make setup` (se não existir)
9. ensure_suap_deploy_dirs (lib/common.sh): diretórios de runtime com o dono do container:
   - Cria (se ausentes): deploy/logs/nginx, deploy/logs/suap, deploy/backup, deploy/sessions,
     deploy/media/tmp, deploy/pdf/tmp e deploy/status.txt (healthy)
   - chown -R 33:33 em deploy/ (root ou sudo); sem sudo, fallback chmod -R o+rwX.
     NUNCA troca o dono para o usuário atual: web, celery e pdfprinter rodam como www-data (UID 33)
     e, com outro dono, o Celery falha com PermissionError em deploy/media/tmp/pymp-*
   - Aplica chmod 777 em deploy/logs/nginx (o Nginx do container grava logs com outro usuário)
10. Exibir menu interativo de gerenciamento (14 opções + sair)
11. Executar target do Makefile conforme opção escolhida
```

### Variáveis Necessárias

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `SUAP_DEPLOY_DIR` | `/opt/suap_deploy` | Caminho do suap_deploy |
| `SUAP_DEPLOY_GIT_URL` | *(obrigatório, sem padrão)* | URL do repositório |

### Comandos de Gerenciamento (via Makefile do suap_deploy)

```bash
cd $SUAP_DEPLOY_DIR

# Gerenciamento básico
make help              # Listar todos os targets disponíveis
make setup             # Setup interativo (modo imagem, .env, nginx, certs)
make up                # Iniciar serviços (respeita COMPOSE_PROFILES do .env)
make down              # Parar serviços
make restart           # Reiniciar (down + up)
make status            # Ver status dos containers
make logs              # Ver logs (SERVICES="web nginx" para filtrar)

# Build
make build             # Build local das imagens (base + app + pdf)

# Acesso ao container
make bash              # Shell no container web
make shell             # Django manage.py shell
make exec COMMAND=...  # Comando arbitrário no container web

# Operações de banco
make begin             # Criar DB + carga inicial (banco novo)
make backup            # Dump do banco em deploy/backup/
make restore DUMP=...  # Restaurar dump
make psql              # Abrir psql usando credenciais do .env
```

### COMPOSE_PROFILES

Os serviços disponíveis são controlados pela variável `COMPOSE_PROFILES` no `.env` do suap_deploy:

| Profile | Serviços |
|---------|----------|
| `default` | web + nginx + pdfprinter + celery |
| `web` | só web + nginx (nó de aplicação) |
| `pdfprinter` | só o pdfprinter |
| `celery` | workers celery (escaláveis) |
| `celery-beat` | scheduler (apenas UM nó em todo o cluster) |
| `celery-flower` | UI de monitoramento em :5555 (apenas UM nó) |
| `ai` | serviço de IA |
| `cron` | **legado/descontinuado** — substituído por celery-beat |
| `local-db` | PostgreSQL em container (só homologação) |
| `local-redis` | Redis em container (só homologação) |

Exemplo para nó único: `COMPOSE_PROFILES=default,celery-beat,celery-flower`

Papéis de nó em multi-servidor: ver `configure-node.sh` abaixo e o guia `docs/DEPLOYMENT.md` (Parte B).

### Cert TLS

O `make setup` gera um certificado auto-assinado via `scripts/gen-cert.sh` se SSL
está habilitado e nenhum cert existe. Em produção, substitua por um certificado válido:

- Certificado: `/etc/ssl/suap/nginx/fullchain.crt`
- Chave privada: `/etc/ssl/suap/nginx/privkey.key` (chmod 600)

O container nginx monta `/etc/ssl/suap/` como volume read-only.

### Logrotate

O suap_deploy inclui configs de logrotate em `logrotate/` (suap_access, suap_error,
suap_email, suap_history). Copie para `/etc/logrotate.d/` no host para rotacionar
os logs em `deploy/logs/`.

### Atalho não interativo: `suap-deploy.sh`

**Arquivo:** `docker/prod/suap-deploy.sh` (comando: `suap-setup deploy …`; `bash docker/prod/suap-deploy.sh …` continua funcionando)

Camada fina sobre o Makefile e o `docker compose` do suap_deploy. Resolve o diretório com
`resolve_suap_deploy_dir()` (de `lib/common.sh`: `SUAP_DEPLOY_DIR`, ou ao lado de `SUAP_DIR`, ou
`~/Projetos/suap_deploy`), valida pré-requisitos e delega com `make -C <dir>` / `docker compose`.
Não duplica a lógica do suap_deploy.

| Comando | Delegação |
|---------|-----------|
| `setup`, `build`, `up`, `down`, `restart`, `status` | `make <alvo>` |
| `pull` | `docker compose pull` |
| `logs [serviço...]` | `make logs SERVICES="..."` |
| `bash`, `shell`, `exec <cmd>` | `make bash` / `make shell` / `make exec COMMAND="..."` |
| `begin`, `psql`, `backup`, `restore <arquivo>` | `make begin` / `psql` / `backup` / `restore DUMP=<caminho absoluto>` |
| `update [--git-pull\|--no-build]` | ver abaixo |
| `image-copy <[usuario@]host> [--with-pdf] [--with-ai] [--dry-run]` | `docker save \| gzip \| ssh <destino> 'gunzip \| docker load'`, com verificação do ID |
| `scale <n>` | `docker compose up -d --scale celery=<n> --no-recreate` |
| `node [opções]` | `configure-node.sh` |
| `profiles` | mostra `COMPOSE_PROFILES`, papel inferido, modo de imagem e `SSL_ENABLED` |
| `check [--db]` | validação (ver abaixo) |
| `fix-perms` | `ensure_suap_deploy_dirs`: recria os diretórios de `deploy/` e aplica `chown -R 33:33` |
| `drain`, `healthy` | `contrib/multi-node/drain.sh` / `healthy.sh` |
| `compose <args>`, `dir` | `docker compose <args>` / imprime o diretório |

**Pré-voo:** `up`, `restart` e `update` recusam rodar se `deploy/media/tmp`, `deploy/logs/suap` ou
`deploy/sessions` não forem graváveis pelo UID 33 (evita o crash loop do Celery) e indicam `fix-perms`.

**`image-copy`:** valida o destino (`[usuario@]host`, sem caracteres especiais) e os nomes de imagem
(`SUAP_IMAGE`; `--with-pdf` e `--with-ai` acrescentam `SUAP_PDF_IMAGE` e `SUAP_AI_IMAGE`); exige que as imagens
existam localmente; mostra tamanho, ID e o commit de `src/suap`, separando as alterações não commitadas em arquivos só de build
(`uv.lock`, `pyproject.toml`, `.dockerignore`, `Dockerfile*`, `docker/`: informativo) e arquivos de código (aviso), e
listando os não versionados; testa `docker version` no destino por SSH (com terminal: `ControlMaster=auto` +
`ControlPersist=300` em um diretório temporário 700, para pedir a senha uma vez; sem terminal: `BatchMode=yes`,
só chave; a conexão compartilhada é encerrada por `trap EXIT`); em falha mostra a saída do `ssh` com dica por
tipo de erro; mostra o andamento (só com terminal): `pv -p -t -e -r -b -s <tamanho da imagem>` se instalado, senão
`dd bs=1M iflag=fullblock status=progress` (suporte detectado por execução de teste, não pelo texto do `--help`,
que é traduzido), medindo o fluxo do `docker save` antes do `gzip`; `SUAP_PROGRESS=auto|pv|dd|none` força a escolha;
informa o tempo da transferência; transfere com `pipefail`
(`docker save | gzip | ssh ... 'gunzip | docker load'`) e compara o ID local com o remoto. `SUAP_SSH_OPTS`
passa opções ao `ssh` (porta, chave). `--dry-run` só imprime o plano. Ao final imprime o `git checkout`
do commit e o `update --no-build` a rodar no destino.

**`update --no-build`:** não faz build nem pull; exige que `SUAP_IMAGE` exista localmente e então executa
`make restart` (ou `make up` se parado). Incompatível com `--git-pull`. Se o build do modo local falha, o
`update` mostra uma mensagem que aponta o `image-copy`.

**`update`:** detecta o modo pela `SUAP_IMAGE` do `.env` (vazia ou `suap:latest` = local).
Local: opcionalmente `git pull --ff-only` em `src/suap` e `src/suap-pdf` (`--git-pull`) e `make build`.
Registry: `docker compose pull`. Depois, se há containers em execução, `make restart` (down com drain + up);
senão `make up`. Encerra com erro se algum passo falhar.

**`check`:** Docker Compose >= 2.30; `make`; `.env`; `SECRET_KEY`, `DATABASE_PASSWORD`, `SUAP_PDF_ACCESS_TOKEN`;
valores de exemplo em `SITE_URL`/`ALLOWED_HOSTS`; `web` em `ALLOWED_HOSTS` (reprova: o health check `web:8000` recebe 400 DisallowedHost) e `nginx` (ambos reprovam: o health check do nginx também recebe 400 `DisallowedHost`, confirmado em log), nos nós com profile `default` ou `web`; `DEBUG`; profiles desconhecidos/legados; beat/flower ativos e
senha padrão do Flower; coerência entre `SSL_ENABLED`, o symlink do nginx e o certificado em
`/etc/ssl/suap/nginx/`; nó `web` com SSL ligado; conectividade TCP com PostgreSQL e Redis
(`host.docker.internal` é testado como `127.0.0.1`); formato do broker (`redis://:SENHA@host`; sem o `:` o Redis
lê a senha como usuário), coerência entre `REDIS_PASSWORD` e `CELERY_BROKER_URL` e autenticação real no Redis
(AUTH + PING via `/dev/tcp` com a senha de `REDIS_PASSWORD` e com a credencial do broker decodificada); gravação do UID 33 em `deploy/`, `media`, `media/tmp`, `logs`, `logs/suap`, `logs/nginx`, `sessions`, `pdf` e `pdf/tmp` (dono 33 com `w`, ou `w` para "outros"; reprova se não) e `status.txt`;
`DRAIN_SECONDS` numérico; com SSL desligado nos nós `web`/`default`, aviso se `SECURE_PROXY_SSL_HEADER` está vazio. Aviso quando `DATABASE_USER=postgres` (exceto com `local-db`). Sai com código 1 se houver falhas (avisos não reprovam).

**`check --db`:** `_check_db_login` executa `python manage.py shell -c <código>` dentro de um container, via
`docker compose exec -T <serviço>` no primeiro serviço em execução entre `web`, `celery`, `celery-beat` e
`celery-flower` (todos usam a mesma imagem e o mesmo `.env`); sem nenhum em execução, usa
`docker compose run --rm -T --no-deps celery` (verificado em teste: o `run` não dispara o `post_start` do web nem
mexe no `status.txt`, e ativa o profile do serviço pelo nome). O código lê `connection.settings_dict` (usuário, banco,
host, porta; **nunca a senha**), chama `ensure_connection()` e executa `select current_user, current_database(),
version()`, imprimindo linhas `DBPROBE conf|ok|fail`. Compara o usuário em uso com `DATABASE_USER` do `.env` (container
desatualizado → falha com orientação de `restart`) e traduz erros comuns do PostgreSQL em dicas. Timeout de 120 s
(`exec`) ou 180 s (`run`).

### Papel do nó: `configure-node.sh`

**Arquivo:** `docker/prod/configure-node.sh` (comando: `suap-setup node configure …`)

Edita o `.env` do suap_deploy para configurar o papel do nó em ambientes multi-servidor/multi-nó.

```
1. Carrega .env do suap-setup; resolve SUAP_DEPLOY_DIR; exige Makefile e .env do suap_deploy
2. Sem opções e em TTY: modo interativo (pergunta cada item mostrando o valor atual);
   com opções (ou --yes): não interativo
3. Valida entradas (papel, portas, --ssl true|false, DRAIN_SECONDS inteiro, flower usuario:senha) e
   recusa em segredos espaço, $, #, aspas, crase ou barra invertida
4. Monta as alterações; descarta as que não mudam o valor atual
5. Mostra a lista chave: atual -> novo (segredos mascarados) e avisos de coerência
   (nó web com SSL ligado; lembrete de nó único para beat/flower; senha padrão do Flower)
6. --dry-run encerra aqui; no modo interativo pede confirmação
7. Backup do .env (.env.bak-<data>), grava as chaves (mesma semântica do set_env_var do setup.sh
   do suap_deploy: troca/descomenta ou acrescenta) e chmod 600
8. --ssl: recria nginx/active/server.conf.template (30-https ou 20-http) e avisa se falta certificado;
   também define SECURE_PROXY_SSL_HEADER (false -> HTTP_X_FORWARDED_PROTO,https; true -> vazio), porque
   vazio faz o Django ignorar o X-Forwarded-Proto do balanceador (settings_base.py do SUAP)
```

| Papel (`--role`) | `COMPOSE_PROFILES` |
|------------------|--------------------|
| `single` | `default,celery-beat,celery-flower` |
| `full` | `default` (sem beat/flower) |
| `web-beat` | `web,celery-beat,celery-flower` (um nó do cluster) |
| `web-celery-beat` | `web,celery,celery-beat,celery-flower` (um nó do cluster) |
| `app` | `web` |
| `async-primary` | `celery,celery-beat,celery-flower,pdfprinter` |
| `async` | `celery` |
| `homolog` | `default,celery-beat,celery-flower,local-db,local-redis` |
| `custom` | valor de `--profiles` |

Opções: `--db-host/--db-port/--db-name/--db-user`, `--redis-host/--redis-port` (db 2 para cache,
db 3 para sessão, db 1 para Celery; a senha é codificada e embutida em `CELERY_BROKER_URL` e
`CELERY_RESULT_BACKEND` como `redis://:SENHA@host:porta/1`, pois o Celery não usa `REDIS_PASSWORD`;
só a senha, sem `--redis-host`, reaproveita host e porta de `REDIS_URL`), `--ssl`, `--site-url` (também `NGINX_SERVER_NAME`; `ALLOWED_HOSTS` é mesclado: mantém as entradas atuais, descarta só o valor de exemplo do `env.sample` e garante `localhost`, `127.0.0.1`, `web` e `nginx`, os hosts dos health checks do compose; `*` é preservado. Em nós com profile `web` ou `default` a lista é completada com `web` e `nginx` mesmo sem `--site-url`, sem remover nada),
`--trusted-proxies`, `--drain-seconds`, `--s3-endpoint/--s3-access-key`, `--flower-auth`, `--yes`, `--dry-run`.
Senhas somente por prompt silencioso ou `NODE_DB_PASSWORD`, `NODE_REDIS_PASSWORD`, `NODE_S3_SECRET_KEY`.
`NODE_SECRET_KEY` grava o `SECRET_KEY` do Django (mínimo 32 caracteres; mesmos caracteres proibidos dos demais segredos): o `make setup` gera uma chave por servidor, e em cluster todos os nós devem usar a mesma.
Sem o suap_deploy no caminho resolvido, `suap-deploy.sh` e `configure-node.sh` mostram `msg_suap_deploy_missing` (instalar via `suap-setup menu` > "SUAP prod (suap_deploy)" ou definir `SUAP_DEPLOY_DIR` no `.env`).

### Reversão (Docker prod)

**Arquivo:** `docker/prod/docker-setup-revert.sh`

```
1. Carrega .env (se existir); calcula SUAP_DEPLOY_DIR como o setup; diretório ausente: skip
2. confirm_destructive: parar a produção
   - make down (remove também suap_static/suap_docker/suap_docs); sem Makefile: docker compose down
3. Volume suap_pgdata (banco local): confirm_destructive + docker volume rm
4. Imagens do compose: confirm_destructive + docker compose down --rmi all
5. revert_dir --destructive em SUAP_DEPLOY_DIR (.env, deploy/media, deploy/backup)
```

Se a confirmação do passo 2 for negada, nada é alterado nos serviços (o diretório ainda pode ser tratado no passo 5).
Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`.

### Documentação Avançada do suap_deploy

Para arquitetura multi-servidor, Vault, drain protocol, media compartilhada (NFS/MinIO)
e outras configurações avançadas, consulte `docs/ADVANCED.md` no repositório suap_deploy e o
guia de implantação (`docs/DEPLOYMENT.md`, Parte B) deste projeto.


---

## Instalação do Docker

**Arquivo:** `docker/install-docker.sh`

Script dedicado para instalação automatizada do Docker Engine e Docker Compose.
É invocado automaticamente quando `check_docker_available()` detecta que Docker
não está instalado e o usuário confirma a instalação.

### Etapas por Distribuição

**Debian/Ubuntu:**

```
1. Instalar dependências: ca-certificates, curl, gnupg
2. Adicionar chave GPG oficial do Docker
3. Adicionar repositório Docker ao apt sources
4. apt-get update
5. apt-get install docker-ce docker-ce-cli containerd.io docker-compose-plugin
```

**Fedora/RHEL/Alma/Rocky:**

```
1. Instalar dnf-plugins-core
2. Adicionar repositório oficial Docker (docker-ce.repo)
3. dnf install docker-ce docker-ce-cli containerd.io docker-compose-plugin
```

**Arch Linux:**

```
1. pacman -S --needed --noconfirm docker docker-compose
```

**macOS:**

```
1. Exibir mensagem informando que Docker Desktop é necessário
2. Exibir URL: https://docs.docker.com/desktop/install/mac-install/
3. exit 0 (sem instalação automática)
```

### Pós-Instalação (Linux)

```bash
# Iniciar e habilitar serviço
systemctl start docker
systemctl enable docker

# Adicionar usuário ao grupo docker (evita necessidade de sudo)
usermod -aG docker $USER

# Verificar instalação
docker --version
docker compose version
```

> **Nota:** É necessário fazer logout e login novamente para que a adição ao
> grupo `docker` tenha efeito.

### Reversão

**Arquivo:** `docker/install-docker-revert.sh` (apenas Linux; no macOS apenas informa que o Docker Desktop deve ser removido manualmente)

```
1. detect_distro e seleção de pacotes/arquivos de repositório por distro
   - deb:  docker-ce docker-ce-cli containerd.io docker-compose-plugin; docker.list e docker.asc
   - rpm:  mesmos pacotes; /etc/yum.repos.d/docker-ce.repo
   - arch: docker docker-compose (sem repositório)
2. Se nenhum pacote/repositório existe: skip (exit 0)
3. confirm_destructive geral (derruba todos os containers da máquina)
4. revert_service: docker.socket, docker, containerd (stop + disable)
5. revert_package de cada pacote (sem perguntar um a um)
6. revert_repo_added: remove repositório/keyring
7. gpasswd -d <usuário> docker (o grupo é preservado)
8. revert_dir --destructive em /var/lib/docker e /var/lib/containerd (confirmação separada)
```

Suporta `REVERT_DRY_RUN=1` (apenas lista as etapas) e `REVERT_ASSUME_YES=1`. É idempotente: sem Docker instalado, encerra com skip.

---

## Stacks Docker Compose

**Arquivos:** `docker/redis-setup.sh`, `docker/postgres-setup.sh`, `docker/dockhand-setup.sh`, `docker/arcane-setup.sh` e os respectivos `*-revert.sh`. Funções compartilhadas em `lib/common.sh`.

### Layout

Cada serviço vive em `${DOCKER_STACKS_DIR:-/opt/docker}/<nome>/`:

| Arquivo | Conteúdo |
|---------|----------|
| `compose.yaml` | Gerado pelo script a cada execução (fonte da verdade: variáveis + `.env`) |
| `.env` | `CHAVE='valor'` das variáveis do stack, chmod 600 (senhas e chaves) |

Os volumes têm nome explícito (`suap-redis-data`, `suap-postgres-data`, `dockhand_data`, `arcane-data`), o que permite reaproveitar os criados antes por `docker run`.

### Funções (`lib/common.sh`)

| Função | Descrição |
|--------|-----------|
| `stack_init <nome>` | Define `STACK_DIR`, `STACK_ENV`, `STACK_FILE`; cria o diretório (sudo se preciso) |
| `stack_env_load <chaves>` | Carrega do `.env` do stack as chaves ainda não definidas (precedência: ambiente > `.env` do stack > padrão do script) |
| `stack_env_write <chaves>` | Grava o `.env` (chmod 600); recusa valores com aspas simples ou quebra de linha |
| `stack_compose <projeto> <args>` | Executa `docker compose --project-name … --env-file … -f …` |
| `stack_adopt_legacy <container> <projeto>` | Se o container não foi criado pelo compose (label `com.docker.compose.project`), pede confirmação e o remove, preservando volumes |
| `stack_revert <nome> <projeto> <container> <volume> <imagem>` | Reversão padrão (ver abaixo) |

### Reversão padrão (`stack_revert`)

```
1. compose.yaml existe: docker compose down --remove-orphans
   senão, container legado: docker rm -f
2. Volume: confirm_destructive + docker volume rm
3. Imagem: confirm_destructive + docker rmi
4. Diretório do stack (guarda segredos): preservado enquanto o volume existir;
   senão, revert_dir --destructive
```

Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`. Idempotente.

### Redis e PostgreSQL

| Serviço | Stack | Container | Volume | Particularidades |
|---------|-------|-----------|--------|------------------|
| Redis | `redis/` | `suap-redis` | `suap-redis-data` | `requirepass` via variável de ambiente do container (evita expandir `$` na senha); AOF habilitado; `--bind 0.0.0.0` |
| PostgreSQL | `postgres/` | `suap-postgres` | `suap-postgres-data` | `listen_addresses=*`, `bytea_output=escape`; `POSTGRES_DB/USER/PASSWORD` só valem na primeira inicialização do volume; collation padrão da imagem (sem `pt_BR.UTF-8`) |

As senhas são solicitadas (ou geradas) apenas quando ainda não existem no ambiente nem no `.env` do stack, e ficam em `.env` (chmod 600).

---

### HAProxy

**Arquivos:** `docker/haproxy-setup.sh`, `docker/haproxy-revert.sh` (usa `stack_revert` com volume vazio).
Stack em `${DOCKER_STACKS_DIR:-/opt/docker}/haproxy/` (`compose.yaml`, `haproxy.cfg` gerado, `.env` chmod 600).

```
1. Carrega .env do suap-setup; check_docker_available; stack_init "haproxy"; stack_env_load das HAPROXY_*
2. Pede HAPROXY_BACKENDS e HAPROXY_SERVER_NAME (TTY) ou falha; valida portas, nomes, host[:porta[:peso 0-256]]
3. Gera HAPROXY_STATS_AUTH (admin:<aleatório>) se vazio
4. TLS: se /etc/ssl/suap/haproxy/suap.pem não existe, gera autoassinado (openssl; certificado + chave
   concatenados); grupo 99 + 640 (uid/gid do haproxy na imagem), fallback 644 (sudo -n, nunca trava em prompt)
5. Gera o haproxy.cfg em arquivo temporário (644) e o valida: docker run --rm <imagem> haproxy -c
6. stack_adopt_legacy; escreve .env e compose.yaml (network_mode host; user "0:0"; segredo de estatísticas por
   variável de ambiente do container: o cfg não contém senha); SELinux Enforcing: sufixo ",z" nos mounts
7. docker compose up -d; se o container já rodava e o cfg mudou: docker kill --signal=HUP (reload sem recriar)
8. Autoteste: estado do container (running e RestartCount 0 após 4 s), HTTP em 127.0.0.1:<porta 80> (301 esperado
   com TLS), handshake TLS em <porta 443> (curl -k) e estado de cada nó pela página de estatísticas (até 20 s para o
   primeiro health check); em falha mostra as últimas linhas do log e a dica correspondente (Permission denied,
   Address already in use) e sai com erro; com nós DOWN, faz GET /ht/ em cada nó com o mesmo Host e traduz o
   código (200, 400 = Host fora do ALLOWED_HOSTS, 301/302/308 = nó com SSL_ENABLED=true, 503 = drain, sem
   conexão = nó desligado/firewall)
```

`HAPROXY_SERVER_NAME` vira o `Host` do health check (`http-check send ... hdr Host`); o script avisa quando é um IP,
porque o Django dos nós rejeita hosts fora do `ALLOWED_HOSTS` e os nós ficam DOWN.

**Por que `user: "0:0"`:** a imagem oficial do HAProxy roda como o usuário `haproxy` (uid 99), e em
`network_mode: host` valem as regras de rede do host, onde só o root abre portas abaixo de 1024
(`net.ipv4.ip_unprivileged_port_start`, 1024 por padrão). Sem root o HAProxy falha com `cannot bind socket
(Permission denied)` em 80 e 443 e reinicia em loop; o navegador vê a conexão ser reiniciada
(`PR_END_OF_FILE_ERROR`). O `haproxy.cfg` gerado traz `user haproxy` e `group haproxy` no `global`, então só o processo
mestre é root e os workers que atendem as requisições rodam sem privilégios. O `haproxy -c` do passo 5 não detecta
isso, porque só valida a sintaxe e não abre as portas.

Configuração gerada: `balance leastconn`; `option httpchk` com `http-check send meth GET uri /ht/ ver HTTP/1.1 hdr Host <site>`
e `http-check expect status 200` (um nó com SSL ligado responde 301 e fica DOWN, em vez de parecer saudável);
`default-server check inter 10000 fastinter 2000 fall 3 rise 2` (nó retirado em ~14 s; `DRAIN_SECONDS` do suap_deploy
deve superar isso); `option redispatch 1`; `option forwardfor`; `X-Forwarded-Proto: https` no frontend TLS;
redirecionamento 80 → 443 (com porta HTTPS ≠ 443, o `Location` leva a porta). `listen stats` em 8404 com `stats auth`.
Reversão: `compose down`; imagem e diretório do stack com confirmação; o certificado nunca é apagado.

---

## Dockhand

**Arquivo:** `docker/dockhand-setup.sh`

### O que é

O [Dockhand](https://dockhand.pro/) é uma interface web para gerenciamento
visual de containers Docker. Permite visualizar, iniciar, parar e inspecionar
containers através do navegador. Sobe via Docker Compose (ver
[Stacks Docker Compose](#stacks-docker-compose)).

### Especificações Técnicas

| Propriedade | Valor |
|-------------|-------|
| Stack | `${DOCKER_STACKS_DIR:-/opt/docker}/dockhand/` (`compose.yaml` + `.env`) |
| Imagem | `fnsys/dockhand:latest` (Docker Hub; sobrescrevível via `DOCKHAND_IMAGE`) |
| Volume de dados | `dockhand_data` → `/app/data` |
| Porta host | 9093 (padrão; configurável via `DOCKHAND_PORT`) |
| Porta container | 3000 |
| Docker Socket | `/var/run/docker.sock` montado como volume |
| Restart policy | `unless-stopped` |
| Nome do container | `dockhand` |

### Etapas

```
1. Source lib/common.sh; carrega .env do suap-setup se existir
2. check_docker_available() → verifica Docker
3. stack_init "dockhand"; stack_env_load DOCKHAND_PORT DOCKHAND_IMAGE
4. stack_adopt_legacy: container "dockhand" criado por docker run → confirmação e remoção
5. stack_env_write (.env, chmod 600) e geração do compose.yaml
6. docker compose pull + up -d --remove-orphans
7. Verificar se o container está em execução
8. Exibir URL de acesso: http://localhost:${DOCKHAND_PORT:-9093}
```

> **Idempotência:** `docker compose up -d` não recria o container se nada mudou;
> se a porta ou a imagem mudaram, ele é recriado mantendo o volume `dockhand_data`.

### Reversão

**Arquivo:** `docker/dockhand-revert.sh` (usa `stack_revert`; ver [Stacks Docker Compose](#stacks-docker-compose))

Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`. Idempotente. O socket
`/var/run/docker.sock` é apenas montado no container e não é alterado.

---

## Arcane

**Arquivo:** `docker/arcane-setup.sh`

### O que é

O [Arcane](https://getarcane.app/) (BSD-3-Clause) é uma interface web para gerenciar containers, stacks Compose, imagens, volumes e redes. Adotado como alternativa ao Dockhand (BSL 1.1, com licença paga para uso empresarial em produção). O script segue a [instalação oficial](https://getarcane.app/docs/get-started/installation) e usa Docker Compose (ver [Stacks Docker Compose](#stacks-docker-compose)).

### Especificações Técnicas

| Propriedade | Valor |
|-------------|-------|
| Imagem | `ghcr.io/getarcaneapp/manager:latest` (sobrescrevível via `ARCANE_IMAGE`) |
| Stack | `${DOCKER_STACKS_DIR:-/opt/docker}/arcane/` (`compose.yaml` + `.env`) |
| Porta host | 3552 (padrão; configurável via `ARCANE_PORT`) |
| Porta container | 3552 |
| Volume de dados | `arcane-data` → `/app/data` |
| Projetos Compose | `ARCANE_PROJECTS_DIR` (padrão `DOCKER_STACKS_DIR`, ou `/opt/docker`), montado no mesmo caminho |
| Docker Socket | `/var/run/docker.sock` montado como volume |
| cgroup | `cgroup: host` |
| Restart policy | `unless-stopped` |
| Nome do container | `arcane` |
| Variáveis do container | `APP_URL`, `PUID`/`PGID` (do usuário atual), `ENCRYPTION_KEY`, `PROJECTS_DIRECTORY` |

### Etapas

```
1. Source lib/common.sh; carrega .env do suap-setup se existir
2. check_docker_available() → verifica Docker
3. stack_init "arcane"; stack_env_load das variáveis ARCANE_*
4. Chave de criptografia (ENCRYPTION_KEY, 32 bytes em hex):
   - ARCANE_ENCRYPTION_KEY (ambiente) ou a do .env do stack
   - senão, a de <state>/arcane.key (versão anterior do script), se existir
   - senão, gera (openssl rand -hex 32, ou /dev/urandom)
5. Cria ARCANE_PROJECTS_DIR (sudo se necessário) e ajusta o dono
6. SELinux Enforcing (getenforce): o compose.yaml inclui
   security_opt: label=disable e o sufixo :z no mount da pasta de projetos
7. stack_adopt_legacy: container "arcane" criado por docker run → confirmação e remoção
8. stack_env_write (.env, chmod 600) e geração do compose.yaml
9. docker compose pull + up -d --remove-orphans
10. Verifica o container e exibe URL, login inicial, pasta de projetos e chave
```

> **Chave de criptografia:** fica no `.env` do stack (chmod 600), fora do `.env`
> do suap-setup, que o wizard reescreve. Perder a chave torna ilegíveis os dados
> do volume `arcane-data`. O login inicial é `arcane` / `arcane-admin`, com troca
> de senha obrigatória.

### Reversão

**Arquivo:** `docker/arcane-revert.sh` (usa `stack_revert`)

O diretório do stack guarda a chave: é preservado enquanto o volume `arcane-data`
existir. A pasta de projetos nunca é apagada. Suporta `REVERT_DRY_RUN=1` e
`REVERT_ASSUME_YES=1`. Idempotente.

### Telemetria (`ARCANE_ANALYTICS_DISABLED`)

O Arcane envia por padrão um heartbeat (versão e identificador da instância) para
`https://checkin.getarcane.app/heartbeat`. O suap-setup define `ANALYTICS_DISABLED=true` no Manager e no
agent (`ARCANE_ANALYTICS_DISABLED=true` por padrão; `false` mantém a telemetria).

### Arcane Agent (vários servidores)

**Arquivos:** `docker/arcane-agent-setup.sh`, `docker/arcane-agent-revert.sh` (usa `stack_revert`).
Stack em `${DOCKER_STACKS_DIR:-/opt/docker}/arcane-agent/` (`compose.yaml` + `.env`, chmod 600). Modo **Direct**:
o Manager conecta no agent pela porta 3553 ([documentação](https://getarcane.app/docs/remote/environments)).

```
1. Carrega .env do suap-setup; check_docker_available; stack_init "arcane-agent"; stack_env_load
2. Exige ARCANE_MANAGER_URL e ARCANE_AGENT_TOKEN (pergunta em TTY, token oculto; senão falha)
3. Valida URL (http/https), porta, token (letras, números, _ . -; aviso se não começa com arc_),
   ARCANE_ANALYTICS_DISABLED e, se informada, ARCANE_AGENT_PROJECTS_DIR (caminho existente)
4. Testa a alcançabilidade do Manager com curl (apenas avisa)
5. stack_adopt_legacy; escreve .env e compose.yaml:
   imagem ghcr.io/getarcaneapp/agent, porta ${ARCANE_AGENT_PORT}:3553, AGENT_MODE=true, AGENT_TOKEN,
   MANAGER_API_URL, ANALYTICS_DISABLED, socket do Docker, volume arcane-agent-data;
   SELinux Enforcing: security_opt label=disable; projetos opcionais montados no mesmo caminho
6. docker compose pull + up -d; verifica o container; imprime a Agent API URL para o environment
```

O environment precisa existir no Manager **antes** do agent (o token é gerado na criação). Validação feita
com Manager e agent reais na mesma máquina: `POST /api/environments` (campos `name`, `apiUrl`, `useApiKey`)
devolve o token `apiKey`; com o agent no ar, `POST /api/environments/{id}/test` retorna `online` e a listagem
de containers do environment passa pelo agent. Reversão: `compose down`; volume, imagem e diretório (token)
com confirmação; lembrar de remover o environment no Manager.

---

## MinIO — Object Storage S3-compatível {#minio-object-storage}

**Arquivo:** `docker/minio-setup.sh`

### O que é

O [MinIO](https://min.io/) é um servidor de object storage compatível com a API
Amazon S3. No contexto do SUAP, é utilizado para armazenamento de arquivos de mídia
e temporários, substituindo o armazenamento local em disco.

O script `docker/minio-setup.sh` **delega para o projeto `suap-minio`**, que fornece
MinIO + Nginx como proxy reverso em containers Docker gerenciados via Makefile.

### Arquitetura de Delegação

```
suap-setup                          suap-minio (SUAP_MINIO_DIR)
┌─────────────────────┐             ┌────────────────────────────────────┐
│ docker/             │             │ Makefile                           │
│   minio-setup.sh ──┼──delega──▶  │ docker-compose.yml                 │
│                     │             │ nginx/ (proxy reverso)             │
│                     │             │ env.sample                         │
└─────────────────────┘             └────────────────────────────────────┘
```

### Especificações Técnicas

| Propriedade | Valor |
|-------------|-------|
| Porta API S3 | 80 (via Nginx) |
| Porta Console de administração | 9001 |
| Gerenciamento | Makefile (up, stop, down, status, logs, pull, update) |
| Repositório upstream | `suap-minio` |

### Variáveis Necessárias

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `SUAP_MINIO_DIR` | `/opt/suap-minio` | Diretório do repositório suap-minio |
| `SUAP_MINIO_GIT_URL` | *(obrigatório)* | URL do repositório |

### Etapas do Script

```
1. Source lib/common.sh
2. require_env_file() → verifica .env do suap-setup
3. load_env_file() → carrega variáveis
4. check_docker_available() → verifica Docker + Docker Compose
5. Definir SUAP_MINIO_DIR (padrão: /opt/suap-minio)
6. Validar SUAP_MINIO_GIT_URL (exit 1 se não definida)
7. Verificar/clonar repositório suap-minio em SUAP_MINIO_DIR:
   - Se não existe: criar diretório pai + git clone
   - Se já existe: msg_skip
8. Verificar existência do Makefile (exit 1 se ausente)
8.1. Garantir que 'make' está instalado:
   - Se ausente: instalar via apt-get (deb), dnf (rpm) ou pacman (arch)
   - Se plataforma desconhecida ou falha: exit 1
9. Configurar .env do suap-minio (se não existir):
   - Copiar env.sample → .env
   - Solicitar credenciais (usuário root, senha, URL de redirect)
   - Aplicar valores via sed no .env
   - Se env.sample não encontrado: exit 1
10. Exibir menu interativo de gerenciamento (5 opções + sair)
11. Executar target do Makefile conforme opção escolhida
12. Exibir comandos úteis e instruções de integração com SUAP
```

### Menu Interativo

```
=== Gerenciamento do MinIO (suap-minio) ===

  Diretório: /opt/suap-minio
  API S3:    http://localhost:80
  Console:   http://localhost:9001

  1) Iniciar MinIO (make up)
  2) Parar MinIO (make stop)
  3) Ver status dos containers
  4) Ver logs
  5) Atualizar imagem do MinIO (make update)
  0) Sair
```

### Configuração do .env do suap-minio

Na primeira execução, o script solicita interativamente:

| Prompt | Variável no .env | Padrão |
|--------|-----------------|--------|
| Usuário root do MinIO | `MINIO_ROOT_USER` | `admin` |
| Senha root do MinIO (mín. 8 caracteres) | `MINIO_ROOT_PASSWORD` | `miniopassword` (fallback) |
| URL de redirecionamento do browser | `MINIO_BROWSER_REDIRECT_URL` | `https://suap.instituicao.edu.br` |

> **Segurança:** Se a senha informada tem menos de 8 caracteres, o script usa
> `miniopassword` como fallback e exibe aviso para alterar em produção.

### Integração com o SUAP

Após iniciar o MinIO, os próximos passos para integrar com o SUAP são:

1. Acessar o console (`http://localhost:9001`) e criar os buckets: `media`, `temp`
2. Criar um Access Key no console
3. Configurar no `.env` do suap_deploy:

```ini
DEFAULT_FILE_STORAGE=djtools.storages.s3.MediaS3Storage
AWS_S3_ENDPOINT_URL=http://<ip-do-servidor-minio>
AWS_ACCESS_KEY_ID=<access-key>
AWS_SECRET_ACCESS_KEY=<secret-key>
```

### Idempotência

- **Clone:** Se o diretório já contém um repositório git, o clone é pulado
- **Configuração .env:** Se `.env` já existe no suap-minio, a configuração é pulada
- **make:** Se instalação do `make` falha, o script encerra com erro informativo

### Reversão

**Arquivo:** `docker/minio-revert.sh`

```
1. Carrega .env (se existir); SUAP_MINIO_DIR (padrão /opt/suap-minio); diretório ausente: skip
2. Registra volumes e imagens dos containers do projeto
   (docker ps -a --filter label=com.docker.compose.project.working_dir=<dir>)
3. Remove os containers: make down (ou make stop, se não houver o target) + docker rm -f
4. Para cada volume registrado: confirm_destructive + docker volume rm
5. Para cada imagem registrada: confirm_destructive + docker rmi
6. revert_dir --destructive em SUAP_MINIO_DIR (clone + .env com credenciais)
```

Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`. Idempotente.

---

## Configuração Nginx Detalhada

**Arquivo:** `nginx/suap`

### Blocos de Configuração

#### Log Format Customizado

```nginx
log_format suap_log '$remote_addr - $remote_user [$time_local] '
                    '"$request" $status $body_bytes_sent '
                    '"$http_referer" "$http_user_agent" '
                    'rt=$request_time uct=$upstream_connect_time '
                    'uht=$upstream_header_time urt=$upstream_response_time';
```

Inclui métricas de performance:
- `rt` — tempo total da requisição
- `uct` — tempo de conexão com o upstream
- `uht` — tempo até receber headers do upstream
- `urt` — tempo total de resposta do upstream

#### Upstream (Balanceamento)

```nginx
upstream suap_server {
    least_conn;           # Balanceia para o server com menos conexões
    server 127.0.0.1:8000;  # Gunicorn local
}
```

#### Servidor Principal (porta 80)

| Diretiva | Valor | Propósito |
|----------|-------|-----------|
| `client_max_body_size` | 100m | Permite uploads grandes (PDFs, planilhas) |
| `proxy_buffer_size` | 128k | Suporta headers HTTP grandes |
| `proxy_buffers` | 4 × 256k | Buffer para respostas do upstream |
| `proxy_read_timeout` | 300s | Timeout para relatórios longos |

#### Arquivos Estáticos e Mídia

```nginx
location /static/ {
    alias /opt/suap/deploy/static/;
    expires 30d;
    access_log off;
}

location /media/ {
    alias /opt/suap/deploy/media/;
    expires 30d;
    access_log off;
}
```

Servidos diretamente pelo Nginx (sem passar pelo Gunicorn), com cache de 30 dias.

#### Páginas de Erro Customizadas

```nginx
error_page 500 502 503 504 /500.html;
error_page 413 /413.html;
```

- 500/502/503/504 — Erro interno ou upstream indisponível
- 413 — Payload muito grande (acima de 100m)

#### Servidor Secundário (porta 8001)

Bloco idêntico ao principal mas na porta 8001. Usado para acesso administrativo
ou monitoramento separado.

---

## Configuração Supervisor Detalhada

### Arquivos de Configuração

#### `supervisor/suap.conf`

```ini
[program:suap]
directory = /opt/suap/
user = www-data
command = /opt/scripts/run_suap.sh
stdout_logfile = /opt/logs/suap_out.log
stderr_logfile = /opt/logs/suap_err.log
redirect_stderr = true
```

#### `supervisor/celery_worker.conf`

```ini
[program:celery_worker]
directory = /opt/suap/
user = www-data
command = /opt/scripts/run_celery_worker.sh
numprocs = 1
autostart = true
autorestart = unexpected
startsecs = 10
stopwaitsecs = 600      # Espera tarefas longas finalizarem
killasgroup = true      # Mata subprocessos também
stopasgroup = true
priority = 997
```

### Scripts Runner

Os runners são scripts intermediários que:
1. Determinam `BASE_DIR` automaticamente
2. Carregam variáveis do `.env` centralizado
3. Aplicam configurações dinâmicas (workers, threads, filas)
4. Executam o processo via `exec` (substituição de processo)

#### `run_suap.sh` — Gunicorn
Todos os runners (`run_suap.sh` e os três do Celery) exportam `VIRTUAL_ENV` e colocam `${VENV_DIR}/bin` no início do `PATH`, equivalente ao `source activate`, para o código do SUAP poder chamar executáveis do venv pelo nome.
Antes do `.env`, o runner lê (sem executar) o locale do sistema (`/etc/default/locale` ou `/etc/locale.conf`) e exporta `LANG`, `LC_*` e `LANGUAGE`, porque o Supervisor pode iniciar o gunicorn sem o pt_BR; o `.env` pode sobrescrever.

```bash
exec $VENV_DIR/bin/gunicorn suap.wsgi:application \
  -w $GUNICORN_WORKERS \
  --threads $GUNICORN_THREADS \
  -b :8000 \
  --user=www-data --group=www-data \
  --log-level=info \
  --max-requests=2000 \          # Recicla workers após 2000 requisições
  --max-requests-jitter=100 \    # Jitter para evitar reinício simultâneo
  --timeout=600
```

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `GUNICORN_WORKERS` | 5 | Número de processos worker (recomendado: 2×CPUs + 1) |
| `GUNICORN_THREADS` | 1 | Threads por worker |

#### `run_celery_worker.sh` — Celery Worker

```bash
exec $VENV_DIR/bin/celery -A suap worker \
  --autoscale=$CELERY_MAX_WORKERS,$CELERY_MIN_WORKERS \
  -l INFO \
  -Q $CELERY_QUEUE \
  [--max-memory-per-child=$CELERY_MAX_MEMORY_PER_CHILD] \
  [--max-tasks-per-child=$CELERY_MAX_TASKS_PER_CHILD] \
  [$CELERY_EXTRA_ARGS]
```
As opções entre colchetes só entram na linha se a variável estiver definida.

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `CELERY_MAX_WORKERS` | 5 | Máximo de workers (autoscale) |
| `CELERY_MIN_WORKERS` | 2 | Mínimo de workers (autoscale) |
| `CELERY_QUEUE` | `geral,beat` | Filas monitoradas |
| `CELERY_MAX_MEMORY_PER_CHILD` | *(vazio)* | Opcional: `--max-memory-per-child` (KiB) |
| `CELERY_MAX_TASKS_PER_CHILD` | *(vazio)* | Opcional: `--max-tasks-per-child` |
| `CELERY_EXTRA_ARGS` | *(vazio)* | Opcional: argumentos extras (ex.: `--events`) |

#### `run_celery_beat.sh` — Celery Beat (Scheduler)

Executa o scheduler do Celery que dispara tarefas periódicas conforme configurado
no código do SUAP.

#### `run_celery_flower.sh` — Celery Flower (Monitor)

Interface web para monitoramento de tarefas do Celery.

| Variável | Padrão | Descrição |
|----------|--------|-----------|
| `CELERY_BROKER_URL` | `redis://127.0.0.1:6379/3` | URL do Redis broker |
| `CELERY_FLOWER_AUTH` | `admin:admin` | Credenciais de acesso |

Acesso: `http://servidor:5555`

---

## Variáveis de Ambiente

### Arquivo `.env` Centralizado

Localizado na raiz do repositório suap-setup. Gerado pelo wizard interativo
na primeira execução do `setup.sh`.

### Variáveis de Desenvolvimento

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `PYTHON_VERSION` | String | `3.12` | Versão do Python a instalar/usar (compatível: 3.12+ ou conforme recomendação do IFRN à época) |
| `BASE_DIR` | Path | `$HOME/Projetos` | Diretório raiz para projetos |
| `SUAP_DIR` | Path | `${BASE_DIR}/suap` | Diretório do código SUAP |
| `VENV_DIR` | Path | `${SUAP_DIR}/.venv` | Diretório do virtualenv |
| `SUAP_GIT_URL` | URL | *(obrigatório)* | URL do repositório Git |

### Variáveis de Infraestrutura

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `POSTGRES_VERSION` | String | `16` | Versão do PostgreSQL a instalar via repositório PGDG (compatível: 16+ ou conforme recomendação do IFRN à época) |

### Variáveis de Produção (adicionais)

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `GUNICORN_WORKERS` | Int | `5` | Workers do Gunicorn (recomendado: 2n+1) |
| `GUNICORN_THREADS` | Int | `1` | Threads por worker |
| `CELERY_BROKER_URL` | URL | `redis://127.0.0.1:6379/3` | URL do broker Redis |
| `CELERY_FLOWER_AUTH` | String | `admin:admin` | Credenciais do Flower (user:pass) |
| `CELERY_MAX_WORKERS` | Int | `5` | Máximo de workers Celery (autoscale) |
| `CELERY_MIN_WORKERS` | Int | `2` | Mínimo de workers Celery (autoscale) |
| `CELERY_QUEUE` | String | `geral,beat` | Filas do Celery (separadas por vírgula) |
| `CELERY_MAX_MEMORY_PER_CHILD` | Int (KiB) | *(vazio)* | `--max-memory-per-child` do worker; só entra se definido |
| `CELERY_MAX_TASKS_PER_CHILD` | Int | *(vazio)* | `--max-tasks-per-child` do worker; só entra se definido |
| `CELERY_EXTRA_ARGS` | String | *(vazio)* | Argumentos livres adicionais do worker |

### Variáveis Docker

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `SUAP_IMAGE` | String | *(solicitado pelo wizard)* | Imagem Docker principal do SUAP no registry |
| `SUAP_PDF_IMAGE` | String | *(solicitado pelo wizard)* | Imagem Docker do serviço de geração de PDFs |
| `SUAP_AI_IMAGE` | String | *(solicitado pelo wizard)* | Imagem Docker do serviço de inteligência artificial |
| `SUAP_DEPLOY_DIR` | Path | `/opt/suap_deploy` | Diretório do repositório suap_deploy |
| `SUAP_DEPLOY_GIT_URL` | URL | *(obrigatório, sem padrão)* | URL do repositório suap_deploy |

> **Nota:** As variáveis `SUAP_IMAGE`, `SUAP_PDF_IMAGE` e `SUAP_AI_IMAGE` só são
> gravadas no `.env` quando definidas (ou seja, quando o usuário executa o Docker dev —
> "SUAP dev (docker compose)"). Se o usuário nunca selecionou essa opção, essas variáveis não estarão
> presentes no arquivo.

### Variáveis MinIO

| Variável | Tipo | Padrão | Descrição |
|----------|------|--------|-----------|
| `SUAP_MINIO_DIR` | Path | `/opt/suap-minio` | Diretório do repositório suap-minio |
| `SUAP_MINIO_GIT_URL` | URL | *(obrigatório)* | URL do repositório Git do suap-minio |

### Exemplo Completo de .env

```ini
# =============================================================
# Configuração centralizada do suap-setup
# =============================================================

# Versão do Python a ser utilizada (compatível: 3.12+ ou conforme recomendação do IFRN à época)
PYTHON_VERSION=3.12

# Diretório base para instalação
BASE_DIR=/opt

# Diretório onde o código SUAP será clonado
SUAP_DIR=${BASE_DIR}/suap

# Diretório do virtualenv
VENV_DIR=${BASE_DIR}/venv

# URL do repositório Git do SUAP
SUAP_GIT_URL=git@gitlab.exemplo.com:org/suap.git

# --- Gunicorn (produção) ---
GUNICORN_WORKERS=5
GUNICORN_THREADS=1

# --- Celery (produção) ---
CELERY_BROKER_URL=redis://127.0.0.1:6379/3
CELERY_FLOWER_AUTH=admin:senhasegura
CELERY_MAX_WORKERS=5
CELERY_MIN_WORKERS=2
CELERY_QUEUE=geral,beat

# --- PostgreSQL ---
# Versão do PostgreSQL a instalar (compatível: 16+ ou conforme recomendação do IFRN à época)
POSTGRES_VERSION=16

# --- Docker ---
# Variáveis de imagem: presentes apenas se o Docker dev foi executado
# SUAP_IMAGE=registry.exemplo.com:5000/org/suap
# SUAP_PDF_IMAGE=registry.exemplo.com:5000/org/suap-pdf:latest
# SUAP_AI_IMAGE=registry.exemplo.com:5000/org/suap-ai:latest
SUAP_DEPLOY_DIR=/opt/suap_deploy
SUAP_DEPLOY_GIT_URL=git@gitlab.instituicao.edu.br:org/suap_deploy.git  # obrigatório, sem valor padrão

# --- MinIO ---
# Diretório do repositório suap-minio
SUAP_MINIO_DIR=/opt/suap-minio

# URL do repositório Git do suap-minio (obrigatório, sem valor padrão)
SUAP_MINIO_GIT_URL=git@gitlab.instituicao.edu.br:org/suap-minio.git
```

### Carregamento de Variáveis

O `load_env_file()` realiza expansão de variáveis durante o carregamento:

```
BASE_DIR=/opt           → BASE_DIR="/opt"
SUAP_DIR=${BASE_DIR}/suap  → SUAP_DIR="/opt/suap" (expandido)
VENV_DIR=${BASE_DIR}/venv  → VENV_DIR="/opt/venv" (expandido)
```

Isso permite que os valores referenciem variáveis definidas anteriormente no arquivo.

**Sem `eval`.** A expansão é feita por `env_expand_value()` (e pela cópia `_env_expand` embutida em cada `supervisor/run_*.sh`, que rodam sem `lib/common.sh`). Ela só trata: aspas duplas externas (removidas), aspas simples externas (valor literal, sem expansão), `${NOME}` de variáveis já definidas, `$HOME` e `~/` inicial. Todo o resto é preservado como texto, então senhas com `;`, `$(...)`, crases, `&` ou `$` não executam comandos nem são alteradas. Antes da v1.1.3 os valores passavam por `eval echo`, que executava esse conteúdo.

---

## Testes Automatizados

### Framework

O projeto usa [bats-core](https://github.com/bats-core/bats-core) (Bash Automated
Testing System) com as bibliotecas auxiliares:

- **bats-assert** — assertions (`assert_success`, `assert_output`, `assert_line`)
- **bats-support** — funções de suporte (`fail`, formatação de output)

As dependências são resolvidas automaticamente por `tests/run_tests.sh`: se o
`bats` estiver instalado no sistema (no `PATH`) e as bibliotecas auxiliares
disponíveis em caminhos padrão, elas são usadas diretamente; caso contrário, são
baixadas sob demanda para `tests/.cache/` (diretório ignorado pelo git) via
`git clone`. Não há git submodules nem código de terceiros versionado no
repositório.

### Execução

```bash
# Executar todos os testes (exceto integração)
# As dependências de teste são resolvidas/baixadas automaticamente na 1ª execução
./tests/run_tests.sh

# Por categoria
./tests/run_tests.sh unit
./tests/run_tests.sh property
./tests/run_tests.sh smoke
./tests/run_tests.sh integration  # requer Docker
./tests/run_tests.sh all
```

### Categorias de Teste

#### Testes Unitários (`tests/unit/`)

Testam funções individuais de `lib/common.sh` em isolamento:

| Arquivo | O que testa |
|---------|-------------|
| `test_common_functions.bats` | `msg_action`, `msg_skip`, `msg_error`, `is_pkg_installed`, `check_docker_available`, `load_env_file`, `resolve_git_url` |
| `test_dev_flow.bats` | Idempotência, geração de configs, detecção de deps |
| `test_prod_flow.bats` | Validação de root, menu Supervisor, permissões, clone |
| `test_interactive_wizard.bats` | Wizard interativo de .env |
| `test_doctor.bats`, `test_configure.bats`, `test_adopt.bats`, `test_update.bats`, `test_vm_common.bats`, `test_vm_detect.bats`, `test_celery_runner.bats` | `doctor`, `configure`, `host adopt`, `host update` (flags, pip/uv, papéis, rollback, `--ref`, sudo), funções de VM, detecção de configs e o runner do worker |
| `test_paths.bats`, `test_dispatcher.bats`, `test_release_build.bats`, `test_install.bats`, `test_self_update.bats`, `test_config_migrate.bats` | Comando `suap-setup`, caminhos, release, instalador, `self-update` e `config migrate` (veja "Testes do CLI") |

#### Testes de Propriedade (`tests/property/`)

Validam propriedades universais com inputs gerados aleatoriamente (mínimo 100
iterações por propriedade):

| Propriedade | Arquivo | O que valida |
|:-:|---------|-------------|
| 1 | `test_env_roundtrip.bats` | Escrever e ler .env preserva valores |
| 2 | `test_distro_paths.bats` | Classificação de distro produz caminhos corretos |
| 3 | `test_routing.bats` | Roteamento do menu mapeia corretamente |
| 4 | `test_idempotency.bats` | Segunda execução pula etapas |
| 5 | (em `test_dockhand.bats`) | Re-execução do Dockhand é idempotente |
| 6 | `test_env_roundtrip.bats` | Round-trip do wizard preserva valores |
| 7 | `test_env_roundtrip.bats` | Fallback de .env encerra com exit 1 |
| 8 | `test_msg_action.bats` | Todos os scripts usam msg_action |

#### Testes de Fumaça (`tests/smoke/`)

Validação estática de arquivos de configuração (não executam os scripts):

| Arquivo | O que valida |
|---------|-------------|
| `test_nginx_config.bats` | Diretivas do `nginx/suap` (upstream, ports, buffers) |
| `test_supervisor_confs.bats` | Formato dos `.conf` do Supervisor |
| `test_docker.bats` | YAML dos docker-compose, Dockerfiles |
| `test_dockhand.bats` | Script do Dockhand (source, idempotência, porta) |
| `test_install_docker.bats` | Script install-docker.sh (cases por distro) |
| `test_doctor.bats`, `test_adopt.bats`, `test_update_wrappers.bats` | `doctor`, `host adopt` e wrappers do update ponta a ponta em VM fictícia (diretório temporário, `supervisorctl` falso) |
| `test_stack_scripts.bats` | Scripts de stacks Docker (redis, postgres, arcane, haproxy, minio) com `docker` falso: arquivos gerados, `.env` modo 600, revert em `--dry-run` |

#### Testes de Integração (`tests/integration/`)

Executam fluxos completos em containers Docker isolados:

| Arquivo | Cenário |
|---------|---------|
| `test_dev_debian.bats` | Dev flow em container Debian |
| `test_dev_rpm.bats` | Dev flow em container Fedora |
| `test_prod_debian.bats` | Prod flow em container Debian |
| `test_prod_rpm.bats` | Prod flow em container Fedora |

Requerem Docker instalado. Usam Dockerfiles em `tests/integration/` que simulam
um sistema limpo.

---

## Apêndice: Códigos de Saída

| Código | Significado |
|--------|-------------|
| 0 | Sucesso |
| 1 | Erro genérico (opção inválida, pacote falhou, .env ausente, SUAP_GIT_URL vazia) |
| 2 | Script alvo não encontrado (wrapper) |
| 3 | Distribuição não suportada ou `/etc/os-release` ausente |
