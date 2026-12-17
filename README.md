# SUAP Setup

## Introdução

Repositório de scripts de automação para preparar ambientes SUAP em Linux e macOS, com suporte para:

- **Debian/Ubuntu** (apt)
- **Fedora/RHEL/CentOS/AlmaLinux/Rocky Linux** (dnf)
- **Arch/Manjaro/EndeavourOS** (pacman)
- **macOS** (Homebrew)
- **Docker** (qualquer sistema com Docker Engine)

Os scripts automatizam instalação de dependências, configuração de ambiente Python, download/atualização do código SUAP, implantação de serviços de produção via Supervisor e orquestração de containers Docker.

## Documentação

- [Guia de Implantação (Deploy)](docs/DEPLOYMENT.md) — planejamento, dimensionamento, passo a passo de homologação e produção
- [Documentação Técnica](docs/TECHNICAL.md) — arquitetura interna, fluxo de cada script, variáveis de ambiente, testes

## Pré-requisitos
- Acesso ao repositório Git do SUAP
- Conexão com a internet
- Permissões de `sudo` (para scripts de produção e infraestrutura)
- Para opções Docker: Docker e Docker Compose (o script pode instalar automaticamente)
- Para macOS: Homebrew instalado
## Instalação
O caminho principal é o comando único `suap-setup`, instalado a partir de uma release do GitHub (tarball), sem precisar clonar o repositório.
### Linux
```bash
curl -fsSL https://github.com/danielslz/suap-setup/releases/latest/download/install.sh | sudo bash
```
O `curl | bash` executa o `install.sh` sem conferência prévia (o tarball que ele baixa é conferido). Para conferir também o instalador, baixe-o e confira com o `SHA256SUMS` da mesma release antes de executar, como na instalação manual abaixo.

O instalador baixa o tarball da última release estável, confere o `SHA256SUMS` e instala em `/opt/suap-setup` (`releases/<versão>`, `current` e `previous`), com o comando em `/usr/local/bin/suap-setup` e a completion do bash em `/usr/share/bash-completion/completions/suap-setup`. Os diretórios de configuração (`/etc/suap-setup`) e de estado (`/var/lib/suap-setup`) são criados com dono `SUDO_USER` e modo 700, para os scripts rodarem sem root quando possível.
Para fixar uma versão (inclusive pré-release): `curl -fsSL …/install.sh | sudo bash -s -- --version v1.2.3`. Opções do `install.sh`: `--prefix`, `--bin-dir`, `--config-dir`, `--state-dir`, `--completion-dir`, `--version`, `--from-dir`, `--migrate-from`, `--no-completion`.
### Instalação manual com verificação
```bash
TAG=v1.2.3   # troque pela versão desejada
BASE=https://github.com/danielslz/suap-setup/releases/download/${TAG}
curl -fsSLO "${BASE}/suap-setup-${TAG}.tar.gz"
curl -fsSLO "${BASE}/SHA256SUMS"
curl -fsSLO "${BASE}/install.sh"                   # opcional: confere também o instalador
sha256sum --ignore-missing -c SHA256SUMS          # no macOS: shasum -a 256 -c SHA256SUMS
tar -xzf "suap-setup-${TAG}.tar.gz"
sudo bash "suap-setup-${TAG}/install.sh" --from-dir "suap-setup-${TAG}"
```
> O `SHA256SUMS` vem do mesmo servidor do tarball: ele protege contra corrupção e download truncado, não contra uma release comprometida.
### macOS
No macOS a instalação não usa `sudo`. O programa fica em `~/.local/share/suap-setup`, o comando em `~/.local/bin/suap-setup` (garanta que `~/.local/bin` está no `PATH`), a configuração em `~/.config/suap-setup/.env` e o estado em `~/.local/state/suap-setup`:
```bash
curl -fsSL https://github.com/danielslz/suap-setup/releases/latest/download/install.sh | bash
```
A completion não é instalada automaticamente; adicione ao `~/.bash_profile`: `source <(suap-setup completion bash)`.
### Legado: clone git
O método anterior continua funcionando:
```bash
git clone https://github.com/danielslz/suap-setup.git
cd suap-setup
bash setup.sh
```
Todos os scripts (`bash setup.sh`, `bash docker/prod/suap-deploy.sh …`, `bash deb/suap-dev.sh` etc.) seguem válidos e com o mesmo comportamento. O `.env` e o `.state` ficam na raiz do clone até você migrar (veja "Migrando de um clone git").
## Uso
Na primeira execução, um **wizard interativo** guia a criação do arquivo `.env` com prompts descritivos, exemplos e valores padrão para cada variável.
```bash
suap-setup menu
```
| Comando | Descrição | Script equivalente |
|---|---|---|
| `suap-setup menu` | Menu interativo | `bash setup.sh` |
| `suap-setup host <dev\|prod\|update\|adopt\|redis\|nginx\|postgres>` | Ambiente no host; escolhe `deb`, `rpm`, `arch` ou `macos` conforme a distribuição | `bash <distro>/suap-dev.sh`, `suap-prod.sh`, `suap-update.sh`, `install-*.sh` |
| `suap-setup docker <dev\|prod\|install>` | Via Docker: SUAP dev, SUAP prod (suap_deploy) e instalação do Docker | `docker/dev/docker-setup.sh`, `docker/prod/docker-setup.sh`, `docker/install-docker.sh` |
| `suap-setup doctor [--role R] [--mode native\|docker] [--no-fetch] [--ask-key] [--check-db]` | Diagnóstico somente leitura de uma VM (OK/WARN/FAIL; sai com 1 se houver FAIL) | `lib/cmd-doctor.sh` |
| `suap-setup configure [--detect] [--yes] [--role R] [--mode M] [--dry-run]` | Assistente reexecutável do `.env` da VM; `--detect` pré-preenche a partir do Supervisor, runners, Nginx e Redis existentes | `lib/cmd-configure.sh` |
| `suap-setup host adopt [--role R] [--only P,...] [--no-env] [--dry-run] [--yes]` | Adota uma VM já configurada à mão: instala só os `.conf` do Supervisor e os `run_*.sh` do papel (ou só dos programas de `--only`, ex.: `celery_worker`), com backup | `lib/cmd-adopt.sh` |
| `suap-setup stack <redis\|postgres\|dockhand\|arcane\|arcane-agent\|haproxy\|minio>` | Stacks Docker de apoio | `docker/<nome>-setup.sh` |
| `suap-setup deploy <comando…>` | Opera o suap_deploy sem trocar de pasta (`help` lista os comandos) | `docker/prod/suap-deploy.sh` |
| `suap-setup node configure [opções]` | Configura o papel de um nó (multi-servidor) | `docker/prod/configure-node.sh` |
| `suap-setup revert [grupo] <alvo>` | Reverte uma funcionalidade. Grupos: `host`, `docker`, `stack`. Sem grupo, `redis` e `postgres` referem-se ao stack Docker; o grupo `host` aceita os mesmos alvos de `suap-setup host`, mas só existe script de reversão de host para `dev` nesta versão; um alvo sem script termina com erro (código 2) | scripts `*-revert.sh` |
| `suap-setup config path` | Mostra o `.env` e o diretório de estado em uso | |
| `suap-setup config migrate [--from DIR] [--dry-run]` | Copia `.env` e estado de um clone para os caminhos novos | |
| `suap-setup self-update [--check] [--version vX.Y.Z] [--rollback]` | Atualiza o programa | |
| `suap-setup version` | Mostra a versão instalada | |
| `suap-setup completion bash` | Imprime o script de autocompletar | |
| `suap-setup help` | Lista os comandos | |
Exemplos:
```bash
suap-setup host dev                        # ambiente de desenvolvimento no host
sudo suap-setup host prod                  # produção nativa (requer root)
suap-setup stack haproxy                   # balanceador para os nós do suap_deploy
suap-setup deploy update --migrate         # atualiza o suap_deploy e roda migrate
suap-setup revert redis                    # reverte o Redis Docker
suap-setup revert host dev                 # reverte o ambiente de desenvolvimento do host
suap-setup configure --detect              # monta o .env da VM a partir da configuração existente
suap-setup doctor                          # verifica se a VM está saudável (papel lido do .env)
suap-setup host adopt --role app --dry-run # mostra o que seria instalado no Supervisor
suap-setup host update --dry-run           # mostra o que a atualização faria
```
> Os comandos individuais exigem que o `.env` já exista. Se não existir, o script encerra com erro orientando a executar `suap-setup menu` primeiro.
### Atualização do suap-setup (`self-update`)
```bash
suap-setup self-update                     # instala a última release estável
suap-setup self-update --check             # só informa se há versão nova
suap-setup self-update --version v1.2.3    # fixa uma versão (aceita pré-release e downgrade)
suap-setup self-update --rollback          # volta para a versão anterior
suap-setup version
```
O download e a conferência do `SHA256SUMS` acontecem em um diretório temporário antes de qualquer escrita; se a rede falhar, nada é alterado. Pré-releases (tags com `-`, como `v1.3.0-rc.1`) nunca são escolhidas automaticamente. O `current` aponta para a versão ativa, o `previous` guarda a anterior e as 3 releases mais recentes são mantidas em disco. Em um clone git, o `self-update` recusa a execução e explica como migrar.
### Completion do bash
No Linux a completion é instalada pelo `install.sh`. Para ativar manualmente (ou no macOS): `source <(suap-setup completion bash)`.
## Migrando de um clone git
A migração é explícita e não destrutiva: copia, nunca sobrescreve um destino existente e não altera o clone.
```bash
# 1. instalar o suap-setup e já migrar o clone
curl -fsSL https://github.com/danielslz/suap-setup/releases/latest/download/install.sh | sudo bash -s -- --migrate-from ~/suap-setup
# ou, com o suap-setup já instalado:
suap-setup config migrate --dry-run --from ~/suap-setup   # mostra o que seria copiado
suap-setup config migrate --from ~/suap-setup             # copia .env e .state/*
suap-setup config path                                    # confere os caminhos em uso
```
Depois da migração, os caminhos novos (`/etc/suap-setup/.env` e `/var/lib/suap-setup`) passam a valer também para `bash setup.sh` e os demais scripts do clone. Sem `--from`, o comando só procura um clone em `~/suap-setup` e sugere a migração, sem copiar nada.
Precedência do `.env`: `SUAP_SETUP_ENV_FILE` > `${SUAP_SETUP_CONFIG_DIR}/.env` (se existir) > `<raiz>/.env` do clone (se existir) > local de criação. O estado segue a mesma lógica com `SUAP_SETUP_STATE_DIR`. Detalhes em [docs/TECHNICAL.md](docs/TECHNICAL.md).
## Menu interativo

O `suap-setup menu` (ou `bash setup.sh`) detecta automaticamente o sistema operacional e exibe apenas as opções disponíveis para a plataforma.

**Linux (Debian/RPM/Arch):**

```
=== SUAP Setup ===

Ambiente SUAP (no host)
   1) Configurar ambiente de desenvolvimento
   2) Configurar ambiente de produção
   3) Atualizar SUAP (produção)
   4) Diagnosticar VM (doctor)
   5) Configurar VM (.env: papel, caminhos, parâmetros)
   6) Adotar VM existente (confs/runners do Supervisor)
Serviços (no host)
   7) Instalar Redis
   8) Instalar Nginx
   9) Instalar PostgreSQL
Via Docker
  10) SUAP dev (docker compose)
  11) SUAP prod (suap_deploy)
  12) Dockhand (gerenciador Docker web)
  13) Arcane (gerenciador Docker web)
  14) MinIO (object storage S3)
  15) Redis (porta 6379 exposta)
  16) PostgreSQL (porta 5432 exposta)
  17) HAProxy (balanceador do suap_deploy)
  18) Arcane Agent (host remoto)
   R) Reverter uma funcionalidade
   0) Sair
```

**macOS:**

```
=== SUAP Setup ===

Ambiente SUAP
   1) Configurar ambiente de desenvolvimento

Via Docker
   2) SUAP dev (docker compose)
   3) SUAP prod (suap_deploy)
   4) Dockhand (gerenciador Docker web)
   5) Arcane (gerenciador Docker web)
   6) MinIO (object storage S3)
   7) Redis (porta 6379 exposta)
   8) PostgreSQL (porta 5432 exposta)

   R) Reverter uma funcionalidade
   0) Sair
```

A numeração exibida é sequencial e gerada a partir de uma lista agrupada em seções; internamente cada entrada mantém um id fixo que roteia o script.

A opção **R) Reverter** abre um submenu que lista as funcionalidades que podem ser desfeitas na plataforma atual. A reversão é conservadora: remove apenas o que a instalação criou (registrado em um manifesto de estado), preserva o que já existia no sistema e pede confirmação para operações destrutivas (apagar diretórios/bancos, desinstalar pacotes).

Sem o menu, o mesmo submenu está disponível como `suap-setup revert [grupo] <alvo>` (veja a tabela em "Uso").
No macOS, opções de produção nativa, Redis e Nginx não estão disponíveis (macOS é suportado apenas para desenvolvimento).

## Variáveis de ambiente (`.env`)
Na instalação por release o arquivo fica em `/etc/suap-setup/.env` (macOS: `~/.config/suap-setup/.env`); em um clone git, na raiz do clone. `suap-setup config path` mostra o caminho em uso. Variáveis do próprio suap-setup (não vão no `.env`): `SUAP_SETUP_ENV_FILE` (caminho do `.env`), `SUAP_SETUP_CONFIG_DIR`, `SUAP_SETUP_STATE_DIR`, `SUAP_SETUP_RELEASES_URL` e `SUAP_SETUP_LATEST_TAG` (espelho/teste do `self-update`).

Todas as variáveis compartilhadas entre os scripts são definidas no arquivo `.env` na raiz do repositório. O wizard solicita as variáveis conforme a opção escolhida no menu.

| Variável | Descrição | Padrão (dev) | Padrão (prod) |
|----------|-----------|--------------|---------------|
| `PYTHON_VERSION` | Versão do Python (compatível: 3.12+ ou conforme recomendação do IFRN à época) | `3.12` | `3.12` |
| `POSTGRES_VERSION` | Versão do PostgreSQL (compatível: 16+ ou conforme recomendação do IFRN à época) | `16` | `16` |
| `BASE_DIR` | Diretório base para instalação | `$HOME/Projetos` | `/opt` |
| `SUAP_DIR` | Diretório do código SUAP | `${BASE_DIR}/suap` | `${BASE_DIR}/suap` |
| `VENV_DIR` | Diretório do virtualenv | `${SUAP_DIR}/.venv` | `/opt/venv` |
| `SUAP_GIT_URL` | URL do repositório Git | *(obrigatório)* | *(obrigatório)* |
| `GUNICORN_WORKERS` | Workers do Gunicorn | — | `5` |
| `GUNICORN_THREADS` | Threads por worker | — | `1` |
| `CELERY_BROKER_URL` | URL do broker Redis | — | `redis://127.0.0.1:6379/3` |
| `CELERY_FLOWER_AUTH` | Autenticação do Flower | — | `admin:admin` |
| `CELERY_MAX_WORKERS` | Máximo de workers Celery | — | `5` |
| `CELERY_MIN_WORKERS` | Mínimo de workers Celery | — | `2` |
| `CELERY_QUEUE` | Filas do worker (separadas por vírgula) | — | `geral,beat` |
| `CELERY_MAX_MEMORY_PER_CHILD` | Recicla o processo filho do worker acima de N KiB (opcional) | — | *(desligado)* |
| `CELERY_MAX_TASKS_PER_CHILD` | Recicla o processo filho após N tarefas (opcional) | — | *(desligado)* |
| `CELERY_EXTRA_ARGS` | Argumentos extras do worker, ex.: `--events` (opcional) | — | *(nenhum)* |
| `SUAP_NODE_ROLE` | Papel da VM: `app`, `celery`, `app+celery`, `nginx` ou `redis` (`suap-setup configure`) | — | *(definido pelo configure)* |
| `SUAP_NODE_MODE` | `native` (Supervisor) ou `docker` | — | `native` |
| `SUAP_PYTHON_PKG` | Gerenciador Python do update: `pip` ou `uv` | — | detectado no venv (pip nas VMs atuais) |
| `SUAP_PIP_GROUP` | Grupo de `[dependency-groups]` para `pip install . --group` | — | `prod` |
| `SUAP_REQUIREMENTS_FILE` | Arquivo de requisitos do pip (quando não há grupo no `pyproject.toml`) | — | `requirements/production.txt` |
| `SUAP_GIT_BRANCH` | Branch esperada do SUAP (o doctor avisa se diferir) | — | *(vazio)* |
| `SUAP_GIT_SSH_KEY` | Chave SSH do git; se tiver senha, o update a pede uma vez por execução (nunca é gravada) | — | *(chave padrão do usuário)* |
| `SUAP_UPDATE_MIGRATE`, `SUAP_UPDATE_COLLECTSTATIC`, `SUAP_UPDATE_SYNC_PERMISSIONS` | Padrões `yes`/`no` das etapas opcionais do `host update`; o `migrate` só roda se pedido (`--migrate` ou `SUAP_UPDATE_MIGRATE=yes` na VM que aplica as migrations; com várias VMs `app`, em apenas uma) (no papel `celery` só o collectstatic existe, padrão `no`) | — | `no` / `yes` / `no` |
| `SUAP_UPDATE_POST_COLLECTSTATIC_HOOK` | Caminho de um script executado pelo `host update` logo depois do collectstatic (ex.: copiar os estáticos para o S3). Opcional | — | *(nenhum)* |
| `SUAP_UPDATE_POST_CODE_HOOK` | Caminho de um script executado pelo `host update` logo depois de atualizar o código e as dependências (antes do migrate), em qualquer papel; ex.: gravar o arquivo de versão. Opcional | — | *(nenhum)* |
| `SUAP_UPDATE_STOP_TIMEOUT` | Segundos que o `host update` espera os processos antigos (requisições e tarefas em andamento) terminarem antes de atualizar o código | — | `900` |
| `SUAP_UPDATE_RESTART_FLOWER` | `yes` reinicia o `celery_flower` em toda atualização (por padrão só quando as dependências dele mudam) | — | *(vazio)* |
| `SUAP_IMAGE` | Imagem Docker do SUAP no registry | — | *(solicitado pelo wizard no Docker dev)* |
| `SUAP_PDF_IMAGE` | Imagem Docker do serviço de PDF | — | *(solicitado pelo wizard no Docker dev)* |
| `SUAP_AI_IMAGE` | Imagem Docker do serviço de IA | — | *(solicitado pelo wizard no Docker dev)* |
| `SUAP_DEPLOY_DIR` | Diretório do repositório suap_deploy | — | `/opt/suap_deploy` |
| `SUAP_DEPLOY_GIT_URL` | URL Git do suap_deploy | — | *(solicitado pelo wizard)* |
| `DOCKER_STACKS_DIR` | Base dos stacks Docker Compose (Redis, PostgreSQL, Dockhand, Arcane) | — | `/opt/docker` |
| `SUAP_MINIO_DIR` | Diretório do repositório suap-minio | — | `/opt/suap-minio` |
| `SUAP_MINIO_GIT_URL` | URL do repositório Git do suap-minio | — | *(solicitado pelo wizard)* |

## Scripts disponíveis

| Script | Plataforma | Descrição |
|--------|------------|-----------|
| `bin/suap-setup` | Todas | Comando único (`suap-setup`): despacha para os scripts abaixo |
| `install.sh` | Todas | Instalador da release (tarball) |
| `setup.sh` | Todas | Wrapper interativo com detecção de OS |
| `deb/suap-dev.sh` | Debian/Ubuntu | Ambiente de desenvolvimento |
| `rpm/suap-dev.sh` | Fedora/RHEL/Alma/Rocky | Ambiente de desenvolvimento |
| `arch/suap-dev.sh` | Arch Linux | Ambiente de desenvolvimento |
| `macos/suap-dev.sh` | macOS | Ambiente de desenvolvimento |
| `deb/suap-prod.sh` | Debian/Ubuntu | Ambiente de produção |
| `rpm/suap-prod.sh` | Fedora/RHEL/Alma/Rocky | Ambiente de produção |
| `arch/suap-prod.sh` | Arch Linux | Ambiente de produção |
| `deb/suap-update.sh` | Debian/Ubuntu | Atualização de ambiente de produção |
| `rpm/suap-update.sh` | Fedora/RHEL/Alma/Rocky | Atualização de ambiente de produção |
| `arch/suap-update.sh` | Arch Linux | Atualização de ambiente de produção |
| `deb/install-redis.sh` | Debian/Ubuntu | Instala e habilita Redis |
| `rpm/install-redis.sh` | Fedora/RHEL/Alma/Rocky | Instala e habilita Redis |
| `arch/install-redis.sh` | Arch Linux | Instala e habilita Redis |
| `deb/install-nginx.sh` | Debian/Ubuntu | Instala Nginx e configura proxy SUAP |
| `deb/install-postgres.sh` | Debian/Ubuntu | Instala PostgreSQL via repositório PGDG |
| `rpm/install-nginx.sh` | Fedora/RHEL/Alma/Rocky | Instala Nginx e configura proxy SUAP |
| `arch/install-nginx.sh` | Arch Linux | Instala Nginx e configura proxy SUAP |
| `docker/install-docker.sh` | Linux | Instala Docker Engine e Compose |
| `docker/install-docker-revert.sh` | Linux | Remove Docker (serviços, pacotes, repositório, grupo); dados em `/var/lib/docker` só com confirmação |
| `docker/dev/docker-setup.sh` | Todas | Ambiente dev via Docker |
| `docker/dev/docker-setup-revert.sh` | Todas | Reverte o ambiente dev Docker (down; volumes e imagens com confirmação) |
| `docker/prod/docker-setup.sh` | Todas | Ambiente prod via Docker |
| `docker/prod/suap-deploy.sh` | Todas | Atalho não interativo para o suap_deploy (build, up, down, update, logs, backup, check…) |
| `docker/prod/configure-node.sh` | Todas | Configura o papel do nó (profiles, DB/Redis, SSL, S3) no `.env` do suap_deploy |
| `docker/prod/docker-setup-revert.sh` | Todas | Reverte o ambiente prod Docker (make down; banco, imagens e diretório com confirmação) |
| `docker/dockhand-setup.sh` | Todas | Interface web para gerenciamento Docker |
| `docker/dockhand-revert.sh` | Todas | Reverte o Dockhand (container; volumes e imagem com confirmação) |
| `docker/arcane-setup.sh` | Todas | Arcane: interface web para gerenciamento Docker (alternativa livre ao Dockhand) |
| `docker/arcane-revert.sh` | Todas | Reverte o Arcane (container; volume, imagem e chave com confirmação) |
| `docker/haproxy-setup.sh` | Linux | HAProxy em container: termina o TLS e balanceia os nós do suap_deploy (health check em `/ht/`, pesos, estatísticas) |
| `docker/arcane-agent-setup.sh` | Linux | Arcane Agent (modo Edge; Direct opcional) em um host remoto, para o Manager gerenciar vários servidores |
| `docker/arcane-agent-revert.sh` | Linux | Reverte o Arcane Agent (container; volume, imagem e token com confirmação) |
| `docker/haproxy-revert.sh` | Linux | Reverte o HAProxy (container; imagem e diretório do stack com confirmação; certificado preservado) |
| `docker/minio-setup.sh` | Todas | Setup do MinIO (object storage S3-compatível) via Docker |
| `docker/minio-revert.sh` | Todas | Reverte o MinIO (containers; volumes, imagens e diretório com confirmação) |
| `docker/redis-setup.sh` | Todas | Redis em container Docker com porta 6379 exposta |
| `docker/postgres-setup.sh` | Todas | PostgreSQL em container Docker com porta 5432 exposta |
| `docker/postgres-revert.sh` | Todas | Reverte o PostgreSQL Docker (container; volume com confirmação) |
| `docker/redis-revert.sh` | Todas | Reverte o Redis Docker (container; volume com confirmação) |

## Ambiente de desenvolvimento

Os scripts de desenvolvimento realizam:

- Instalação de dependências do sistema (halt imediato em caso de falha)
- Instalação do `wkhtmltopdf` (binário estático, pois foi removido dos repositórios das distros)
- Configuração interativa de locale e timezone: se diferentes do padrão do SUAP (`pt_BR.UTF-8` / `America/Fortaleza`), o script pergunta se deseja ajustar
- Instalação do [UV](https://docs.astral.sh/uv/) (com detecção em `~/.cargo/bin` e `~/.local/bin`)
- Clone ou atualização do código SUAP
- Geração de `settings.py` e `.env` a partir dos samples
- Criação de virtualenv com Python 3.12+ (versão configurável via `PYTHON_VERSION` no `.env`)
- Instalação de dependências via `uv sync --group dev` ou `uv pip install -r requirements/development.txt`

## Ambiente de produção

Os scripts de produção (requerem root) realizam:

- Instalação de dependências do sistema (halt imediato em caso de falha)
- Configuração interativa de locale e timezone (padrão `pt_BR.UTF-8` / `America/Fortaleza`; pergunta apenas se diferente do padrão)
- Clone com `git clone --depth 1` ou atualização do código
- Criação de virtualenv com `python3 -m venv`
- Instalação de dependências via `pip install . --group prod` ou `pip install -r requirements/production.txt`
- Menu interativo para configurar Supervisor (SUAP / Celery / Ambos)
- Deploy de configurações do Supervisor com recarga condicional
- Garantia de UID/GID 33 para `www-data` (compatibilidade com suap_deploy)
- Ajuste de permissões (`chown www-data`)

### Caminhos do Supervisor por distribuição

| Distribuição | Diretório de configuração |
|-------------|--------------------------|
| Debian/Ubuntu | `/etc/supervisor/conf.d/` |
| Fedora/RHEL/Alma/Rocky | `/etc/supervisord.d/` |
| Arch Linux | `/etc/supervisor.d/` |

## Atualização de produção

Os scripts de atualização (`deb/suap-update.sh`, `rpm/suap-update.sh`, `arch/suap-update.sh`) automatizam o processo de atualização do SUAP em servidores de produção:

0. Se o código já está no commit do remoto, o update informa "já está atualizado" e **encerra sem tocar nos serviços** (`--force` executa o fluxo completo mesmo assim)
1. Parar os serviços do Supervisor do papel da VM (ou todos, se o papel não estiver definido) e **esperar os processos antigos terminarem** (requisições e tarefas em andamento; até `SUAP_UPDATE_STOP_TIMEOUT`, padrão 900 s) antes de tocar no código
2. Atualizar código-fonte (`git pull`, ou `git fetch` + checkout de `--ref <tag|branch>`), gravando o commit anterior para rollback
3. Atualizar dependências Python com o gerenciador já usado pelo venv: **pip** por padrão (`pip install . --group prod` quando o `pyproject.toml` tem o grupo em `[dependency-groups]`, exige pip >= 25.1; senão `requirements/production.txt`); **uv** só quando `SUAP_PYTHON_PKG=uv` ou quando o venv foi criado pelo uv. O script nunca troca o gerenciador sozinho
4. `migrate` e `collectstatic` (papel `app`; pergunta ou segue a flag/`SUAP_UPDATE_*`). No papel `celery` só o `collectstatic` existe (padrão `no`; ative com `SUAP_UPDATE_COLLECTSTATIC=yes` se os relatórios PDF precisam dos estáticos). Se `SUAP_UPDATE_POST_COLLECTSTATIC_HOOK` apontar para um script, ele roda logo depois (ex.: copiar os estáticos para o S3)
5. `sync_permissions` (opcional)
6. Garantir UID/GID 33 do `www-data` e corrigir permissões (`chown www-data`)
7. Reiniciar os serviços do Supervisor. O `celery_flower` não é parado nem reiniciado (não carrega o código do SUAP); ele só reinicia se as dependências dele (flower, celery, kombu, tornado, redis…) mudarem, ou com `--restart-flower`
8. Exibir status, resumo e o `git log` do que mudou, e rodar o `doctor` (use `--no-doctor` para pular)

Flags: `--yes`, `--migrate`/`--no-migrate`, `--collectstatic`/`--no-collectstatic`, `--sync-permissions`/`--no-sync-permissions`, `--restart-flower`, `--no-hooks`, `--force`, `--ref`, `--rollback`, `--dry-run`, `--no-doctor`. Ordem de resolução de cada etapa: flag > `SUAP_UPDATE_MIGRATE`/`SUAP_UPDATE_COLLECTSTATIC`/`SUAP_UPDATE_SYNC_PERMISSIONS` no `.env` > pergunta.

> **Rollback automático em falhas:** Se o `git pull` ou a instalação de dependências falhar, o código volta ao commit anterior e os serviços são reiniciados antes do script encerrar com erro. `suap-setup host update --rollback` volta ao commit salvo na última atualização.
> **Produção sem surpresas:** `--dry-run` mostra tudo o que seria feito sem alterar nada.
## Gerenciando VMs existentes (`configure`, `doctor`, `host adopt`)
Para VMs de produção configuradas manualmente (Ubuntu e demais distros suportadas), o fluxo recomendado em cada VM é:
```bash
sudo suap-setup configure --detect   # monta o .env lendo Supervisor, run_*.sh, Nginx e Redis existentes (somente leitura)
sudo suap-setup doctor               # confere a VM; nada é alterado
sudo suap-setup host adopt --role app --dry-run   # (opcional) padroniza os .conf/runners do Supervisor
sudo suap-setup host update --dry-run
sudo suap-setup host update --yes
```
O papel da VM (`app`, `celery`, `app+celery`, `nginx`, `redis`) fica em `SUAP_NODE_ROLE` e o modo (`native` ou `docker`) em `SUAP_NODE_MODE` no `.env` de cada VM. `nginx` e `redis` têm apenas o `doctor`. Segredos detectados (senha do Redis, `CELERY_FLOWER_AUTH`) são mascarados na tela.
## Docker

### Arquitetura de Delegação

Os scripts Docker do suap-setup **não mantêm Dockerfiles nem docker-compose próprios**. Em vez disso, delegam para os repositórios upstream oficiais:

- **Desenvolvimento** → delega para o `docker-compose.dev.yml` nativo do repositório SUAP
- **Produção** → delega para o Makefile do projeto suap_deploy

Isso garante que a configuração de build esteja sempre sincronizada com o upstream.

### Variáveis Docker (solicitadas pelo wizard do Docker dev)

| Variável | Descrição | Exemplo |
|----------|-----------|---------|
| `SUAP_IMAGE` | Imagem principal do SUAP no registry | `gitlab.instituicao.edu.br:4567/org/suap` |
| `SUAP_PDF_IMAGE` | Imagem do serviço de PDF | `gitlab.instituicao.edu.br:4567/org/suap-pdf:latest` |
| `SUAP_AI_IMAGE` | Imagem do serviço de IA | `gitlab.instituicao.edu.br:4567/org/suap-ai:latest` |

### Desenvolvimento (Docker)

O script `docker/dev/docker-setup.sh` delega para o `docker-compose.dev.yml` do repositório SUAP:

1. Verifica Docker disponível (oferece instalar se ausente)
2. Clona/verifica o repositório SUAP em `SUAP_DIR`
3. Valida existência do `docker/docker-compose.dev.yml` nativo
4. Gera `.env` e `settings.py` a partir dos samples (se necessário)
5. Exporta variáveis de imagens (SUAP_IMAGE, SUAP_PDF_IMAGE, SUAP_AI_IMAGE)
6. Executa `docker compose -f docker/docker-compose.dev.yml build` + `up`

Serviços típicos fornecidos pelo compose do SUAP:

| Serviço | Porta | Descrição |
|---------|-------|-----------|
| web | 8000 | Aplicação SUAP com hot-reload |
| celery | — | Worker Celery |
| celery-beat | — | Agendador de tarefas |
| celery-flower | 5555 | Monitor do Celery |
| redis | 6379 | Cache e broker |
| db | 5432 | PostgreSQL |

```bash
# Iniciar
suap-setup docker dev

# Após iniciar, use diretamente no diretório do SUAP:
cd $SUAP_DIR
docker compose -f docker/docker-compose.dev.yml logs -f
docker compose -f docker/docker-compose.dev.yml exec web bash
docker compose -f docker/docker-compose.dev.yml down
```

Para desfazer, use `R) Reverter > Reverter ambiente dev via Docker` (ou `bash docker/dev/docker-setup-revert.sh`). Executa `docker compose down` (containers e rede); volumes (ex.: PostgreSQL dev) e imagens locais só são removidos com confirmação. O repositório em `SUAP_DIR` (com `.env` e `settings.py` gerados) é preservado.

### Produção (Docker)

O script `docker/prod/docker-setup.sh` delega para o projeto suap_deploy:

1. Verifica Docker disponível
2. Clona/verifica o repositório suap_deploy em `SUAP_DEPLOY_DIR`
3. Garante que `make` está instalado (instala automaticamente se ausente)
4. Configura `.env` de produção via `make setup` (se necessário)
5. Apresenta menu interativo de gerenciamento:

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

Com o stack no ar, as opções 1 e 2 usam `make restart` (que dispara o drain) em vez de `make up`. As opções 12 a 22 chamam o `suap-setup deploy`. A 17 pergunta o destino, mostra o plano (`--dry-run`) e pede confirmação; a 19 mostra o que seria apagado e pergunta se apaga agora ou instala o cron. Migrações e permissões gravam no banco compartilhado: rode as opções 15 e 16 em **um único** nó.

O suap_deploy suporta dois modos de imagem: **registry** (pull de imagens pré-construídas) e **local** (build a partir do código-fonte clonado em `./src/suap`). Os serviços ativos são controlados pela variável `COMPOSE_PROFILES` no `.env` do suap_deploy. Inclui OWASP ModSecurity CRS como WAF no Nginx e resource limits por container.

```bash
# Iniciar
suap-setup docker prod

# Ou usar diretamente no diretório do suap_deploy:
cd $SUAP_DEPLOY_DIR
make up
make status
make logs
make down
```

#### Atalho `suap-setup deploy` (sem trocar de pasta)

`suap-setup deploy` (o mesmo que `bash docker/prod/suap-deploy.sh`, que continua funcionando) opera o suap_deploy de qualquer diretório, de forma não interativa (útil por SSH, cron e automações). É uma camada fina: resolve `SUAP_DEPLOY_DIR` e delega para o `make` e o `docker compose` do suap_deploy.

```bash
suap-setup deploy help                  # todos os comandos
suap-setup deploy update --git-pull     # build/pull + restart com drain (ou up, se parado)
suap-setup deploy image-copy op@outro-no   # copia a imagem para outro nó (modo local: compile uma vez)
suap-setup deploy update --no-build        # sobe com a imagem já presente, sem compilar
suap-setup deploy status
suap-setup deploy logs web nginx
suap-setup deploy migrate                 # mostra o plano e aplica após confirmação (UM só nó)
suap-setup deploy sync-permissions
suap-setup deploy update --git-pull --migrate --sync-permissions   # tudo em sequência, antes do restart
suap-setup deploy scale 3               # workers celery
suap-setup deploy backup
suap-setup deploy check                 # valida .env, TLS, DB/Redis, profiles, drain
suap-setup deploy check --db            # + login no banco com o Django do container
```

Comandos: `setup`, `build`, `pull`, `up`, `down`, `restart`, `update`, `image-copy`, `status`, `logs`, `scale`, `bash`, `shell`, `exec`, `begin`, `psql`, `backup`, `restore`, `migrate`, `sync-permissions`, `node`, `profiles`, `check`, `fix-perms`, `clean-tmp`, `drain`, `healthy`, `compose`, `dir`. O `fix-perms` corrige o dono de `deploy/` (33:33, `www-data`), cuja troca para outro usuário faz o Celery falhar com `PermissionError` em `deploy/media/tmp`; `up`, `restart` e `update` recusam rodar nesse estado. O `clean-tmp` apaga de `deploy/media/tmp` arquivos com mais de N dias (`--days`, padrão 3; `--dry-run` só conta) e `--install-cron` grava um cron diário em `/etc/cron.d/suap-media-tmp` (com mídia em NFS, em um único nó). O `update` detecta o modo de imagem (local ou registry) e usa `restart`, nunca `up`, em um stack em execução.

#### Multi-servidor e multi-nó: `configure-node.sh`

`docker/prod/configure-node.sh` define o papel de um nó editando o `.env` do suap_deploy (com backup `.env.bak-<data>`, segredos mascarados e `--dry-run`):

| Papel (`--role`) | `COMPOSE_PROFILES` |
|---|---|
| `single` | `default,celery-beat,celery-flower` |
| `full` | `default` (web + nginx + pdfprinter + celery, **sem** beat/flower) |
| `web-beat` | `web,celery-beat,celery-flower` (web + beat + flower; **um** nó do cluster) |
| `web-celery-beat` | `web,celery,celery-beat,celery-flower` (como `web-beat`, mais workers; **um** nó do cluster) |
| `app` | `web` |
| `async-primary` | `celery,celery-beat,celery-flower,pdfprinter` |
| `async` | `celery` |
| `homolog` | `default,celery-beat,celery-flower,local-db,local-redis` |

```bash
# Nó de aplicação atrás de balanceador que termina o TLS
NODE_DB_PASSWORD='...' NODE_REDIS_PASSWORD='...' \
suap-setup node configure --role app --db-host 10.0.1.5 --redis-host 10.0.1.5 \
  --ssl false --site-url https://suap.instituicao.edu.br --trusted-proxies 10.0.0.10 --yes
```

Sem opções, em terminal interativo, ele pergunta cada item mostrando o valor atual. Senhas só por prompt silencioso ou variáveis de ambiente. Com senha no Redis, o Celery recebe a senha dentro de `CELERY_BROKER_URL` (`redis://:SENHA@host:6379/1`, com o `:`); o script monta isso e o `check` valida. `celery-beat` e `celery-flower` devem rodar em **um único** nó do cluster. O passo a passo completo (papéis, balanceador/HAProxy, drain protocol, mídia compartilhada, atualização sem downtime) está em [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md#parte-b--docker-suap_deploy).

Para desfazer, use `R) Reverter > Reverter ambiente prod via Docker` (ou `bash docker/prod/docker-setup-revert.sh`). Como derruba a produção, pede confirmação antes de executar `make down`. O volume `suap_pgdata` (banco local), as imagens e o diretório `SUAP_DEPLOY_DIR` (`.env`, `deploy/media`, `deploy/backup`) só são apagados com confirmação separada.

### Instalação do Docker

O script `docker/install-docker.sh` instala Docker Engine e Docker Compose automaticamente:

- **Debian/Ubuntu**: adiciona repositório oficial Docker e instala via apt
- **Fedora/RHEL/Alma/Rocky**: adiciona repositório oficial Docker e instala via dnf
- **Arch Linux**: instala via `pacman -S docker docker-compose`
- **macOS**: exibe URL para download do Docker Desktop

Após instalar, o script habilita o serviço e adiciona o usuário ao grupo `docker`.

Para desfazer, use `R) Reverter > Reverter instalação do Docker` (ou `bash docker/install-docker-revert.sh`). A reversão **derruba todos os containers da máquina**, por isso pede confirmação. Ela para os serviços, desinstala os pacotes, remove o repositório e tira o usuário do grupo `docker`. Imagens e volumes (`/var/lib/docker`, `/var/lib/containerd`) só são apagados com uma segunda confirmação. Suporta `REVERT_DRY_RUN=1` e `REVERT_ASSUME_YES=1`.

### Dockhand

O [Dockhand](https://dockhand.pro/) é uma interface web para gerenciamento de containers Docker. Sobe via Docker Compose (stack em `/opt/docker/dockhand/`; ver [Stacks Docker Compose](#stacks-docker-compose)).

| Propriedade | Valor |
|-------------|-------|
| Imagem | `fnsys/dockhand:latest` (Docker Hub; sobrescrevível via `DOCKHAND_IMAGE`) |
| Volume de dados | `dockhand_data` → `/app/data` |
| Porta de acesso | `http://localhost:9093` (configurável via `DOCKHAND_PORT`) |
| Socket Docker | `/var/run/docker.sock` |
| Restart policy | `unless-stopped` |

O script é idempotente (`docker compose up -d`): se nada mudou, o container não é recriado.

Para usar outra porta, defina `DOCKHAND_PORT` no `.env` ou no ambiente (ex.: `DOCKHAND_PORT=9094 suap-setup stack dockhand`; evite 80, 443 e 8080 se o Nginx do suap_deploy rodar no mesmo servidor) e rode o script de novo: o compose recria o container com a nova porta, mantendo o volume `dockhand_data`.

Para desfazer, use `R) Reverter > Reverter Dockhand` (ou `bash docker/dockhand-revert.sh`). Executa `docker compose down`; o volume, a imagem e o diretório do stack só são apagados com confirmação.

### Arcane

O [Arcane](https://getarcane.app/) é uma interface web livre (BSD-3-Clause) para gerenciamento de containers Docker, stacks Compose, imagens, volumes e redes. É a alternativa ao Dockhand, cuja licença (BSL 1.1) exige plano pago para uso empresarial em produção. O script `docker/arcane-setup.sh` segue a [instalação oficial](https://getarcane.app/docs/get-started/installation) e usa Docker Compose (stack em `/opt/docker/arcane/`).

| Propriedade | Valor |
|-------------|-------|
| Imagem | `ghcr.io/getarcaneapp/manager:latest` (sobrescrevível via `ARCANE_IMAGE`) |
| Container | `arcane` (`restart: unless-stopped`, `cgroup: host`) |
| Porta de acesso | `http://localhost:3552` (configurável via `ARCANE_PORT`) |
| Volume de dados | `arcane-data` → `/app/data` |
| Projetos Compose | `DOCKER_STACKS_DIR` (padrão `/opt/docker`; configurável via `ARCANE_PROJECTS_DIR`) |
| Socket Docker | `/var/run/docker.sock` |
| Login inicial | `arcane` / `arcane-admin` (troca de senha exigida no primeiro acesso) |
| Variáveis opcionais | `ARCANE_PORT`, `ARCANE_IMAGE`, `ARCANE_PROJECTS_DIR`, `ARCANE_APP_URL`, `ARCANE_ENCRYPTION_KEY`, `ARCANE_TZ`, `ARCANE_ANALYTICS_DISABLED` |

O script:

1. Verifica Docker disponível
2. Gera uma `ENCRYPTION_KEY` de 32 bytes (hex) e a guarda no `.env` do stack (modo 600), reutilizando-a nas próximas execuções. Sem a mesma chave, os dados do volume `arcane-data` ficam ilegíveis; **faça backup desse arquivo**. Uma chave antiga em `.state/arcane.key` (versão anterior do script) é aproveitada
3. Cria a pasta de projetos Compose, se necessário. Como ela é a mesma do `DOCKER_STACKS_DIR`, os stacks de Redis, PostgreSQL e Dockhand aparecem no Arcane
4. Em hosts com SELinux em modo Enforcing, gera o compose com `security_opt: label=disable` e `:z` na pasta de projetos (recomendação da documentação oficial)
5. Assume um container criado antes por `docker run` (com confirmação) e sobe o stack

Para acessar de outra máquina, defina `ARCANE_APP_URL` (ex.: `http://servidor:3552`) e libere a porta no firewall. Para mudar a porta, defina `ARCANE_PORT` e rode o script de novo.

Para desfazer, use `R) Reverter > Reverter Arcane` (ou `bash docker/arcane-revert.sh`). Executa `docker compose down`; o volume, a imagem e o diretório do stack (que guarda a chave) só são apagados com confirmação, e o diretório é mantido enquanto o volume existir. A pasta de projetos nunca é apagada.

#### Vários servidores: Manager + Arcane Agent

O Arcane Manager mostra apenas o Docker da máquina em que roda. Para ver outros servidores (por exemplo, os nós do suap_deploy), cada host remoto roda um **Arcane Agent** e aparece na interface como um *environment*. O `docker/arcane-agent-setup.sh` sobe o agent via Docker Compose (stack em `/opt/docker/arcane-agent/`) no **modo Edge** (padrão: o agent conecta de saída no Manager e não publica porta no host). O modo **Direct** (o Manager conecta no agent pela porta 3553) continua disponível com `ARCANE_AGENT_MODE=direct`, mas o Arcane o marcou como obsoleto e vai removê-lo na v3.

1. **Manager** (uma máquina): `ARCANE_APP_URL=http://<ip-do-manager>:3552 suap-setup stack arcane`. A URL precisa ser alcançável pelos agents. Troque a senha padrão (`arcane` / `arcane-admin`) no primeiro acesso.
2. **No Manager**, crie o environment antes de subir o agent: *Environments → Add Environment →* aba **Edge**, informe o nome e clique em *Generate Agent Configuration*. A interface gera o token do agent (`arc_...`); use só o token, o script monta o compose.
3. **No host remoto**, com o token:

   ```bash
   ARCANE_MANAGER_URL=http://<ip-do-manager>:3552 ARCANE_AGENT_TOKEN='arc_...' \
     suap-setup stack arcane-agent
   ```

   Sem as variáveis, o script pergunta a URL do Manager e o token (digitado de forma oculta). No Manager, o environment deve ficar **Online** ou **Standby** (Standby é o estado normal do transporte `poll`, que faz check-in periódico e abre o túnel sob demanda).
4. **Migrar um agent Direct para Edge.** Uma instalação feita antes do modo Edge continua em Direct (o token de um environment Direct não serve para um Edge). Crie um environment Edge no Manager e rode `ARCANE_AGENT_MODE=edge ARCANE_AGENT_TOKEN='arc_...' suap-setup stack arcane-agent` no host; a porta 3553 deixa de ser publicada. Depois remova o environment Direct antigo.

| Variável | Padrão | Descrição |
|---|---|---|
| `ARCANE_MANAGER_URL` | — | URL do Manager visível a partir do host remoto |
| `ARCANE_AGENT_TOKEN` | — | Token do environment (guardado no `.env` do stack, modo 600) |
| `ARCANE_AGENT_MODE` | `edge` | `edge` ou `direct`. Uma instalação existente sem essa variável continua em `direct` até a troca explícita |
| `ARCANE_EDGE_TRANSPORT` | `poll` | Só no modo Edge: `poll` (como o snippet do Manager), `auto`, `websocket` ou `grpc` |
| `ARCANE_AGENT_PORT` | `3553` | Só no modo Direct: porta do agent neste host |
| `ARCANE_AGENT_IMAGE` | `ghcr.io/getarcaneapp/agent:latest` | Imagem |
| `ARCANE_AGENT_PROJECTS_DIR` | vazio | Opcional: pasta de projetos Compose que o Manager poderá gerenciar neste host (montada no mesmo caminho). Sem ela o agent só inspeciona (containers, logs, estatísticas) |
| `ARCANE_TZ` | fuso do host | Fuso horário do container (Manager e agent). Sem isso a imagem usa UTC e os horários registrados (logs, agendamentos) ficam em UTC. Não afeta o cumprimento do painel ("Boa noite"), que usa o fuso do navegador. Ex.: `America/Fortaleza` |
| `ARCANE_ANALYTICS_DISABLED` | `true` | O Arcane envia por padrão um heartbeat de telemetria (versão e identificador da instância) para `checkin.getarcane.app`; o suap-setup o **desliga** no Manager e no agent. Use `false` para mantê-lo |

**Segurança.** O agent monta o socket do Docker e executa os comandos do Manager: equivale a acesso root ao host. No modo Edge, o host remoto não abre porta; basta que ele alcance a porta 3552 do Manager. No modo Direct, libere a porta 3553 do host remoto **somente para o IP do Manager**. Em ambos, a porta 3552 do Manager fica restrita aos agents e à rede administrativa. Para desfazer: `R) Reverter > Reverter Arcane Agent` (ou `bash docker/arcane-agent-revert.sh`), e remova o environment no Manager.

### HAProxy (balanceador do suap_deploy)

O `docker/haproxy-setup.sh` sobe um HAProxy via Docker Compose (stack em `/opt/docker/haproxy/`) para balancear **dois ou mais nós `app`** do suap_deploy. Rode-o em um servidor **sem** o Nginx do suap_deploy, que ocupa as portas 80, 443 e 8080.

| Propriedade | Valor |
|-------------|-------|
| Imagem | `haproxy:lts-alpine` (sobrescrevível via `HAPROXY_IMAGE`) |
| Rede e usuário | `network_mode: host` (preserva o IP do cliente; usa 80, 443 e 8404). O container sobe como `root` só para abrir as portas privilegiadas; o `haproxy.cfg` manda os workers para o usuário `haproxy` |
| Nós | `HAPROXY_BACKENDS=host[:porta[:peso]],...` (ex.: `192.0.2.50:80:3,192.0.2.51:80:1`) |
| Health check | `GET /ht/` com o `Host` de `HAPROXY_SERVER_NAME`; só `200` é saudável (`503` = drain, `301` = nó com SSL ligado) |
| Algoritmo | `leastconn` com pesos (a divisão por peso aparece sob concorrência) |
| TLS | termina em 443 com `/etc/ssl/suap/haproxy/suap.pem` (certificado + chave concatenados; gera autoassinado se ausente); 80 redireciona para 443. `HAPROXY_TLS=false` = somente HTTP |
| Estatísticas | `http://<ip>:8404/` com `HAPROXY_STATS_AUTH` (gerada e guardada no `.env` do stack) |

```bash
HAPROXY_BACKENDS='192.0.2.50:80:3,192.0.2.51:80:1' HAPROXY_SERVER_NAME=suap.instituicao.edu.br \
  suap-setup stack haproxy
```

Sem variáveis, o script pergunta os nós e o nome do site. `HAPROXY_SERVER_NAME` deve ser o **domínio do SUAP** (o mesmo de `--site-url`), não o IP do servidor: ele vira o `Host` do health check, e o Django dos nós só aceita hosts de `ALLOWED_HOSTS`; com um IP os nós respondem 400 e ficam `DOWN` (o script avisa). Sem DNS, aponte o domínio para o IP do HAProxy no arquivo `hosts` do seu computador e acesse pelo domínio. Ao final ele faz um **autoteste**: confere que o container está estável (sem reinícios), que a porta 80 redireciona, que o TLS responde na 443 e o estado de cada nó, e mostra o log com uma dica se algo falhar. Se algum nó estiver `DOWN`, testa cada um com o mesmo `Host` e explica o motivo (400: host fora do `ALLOWED_HOSTS`; 301: nó com `SSL_ENABLED=true`; 503: em drain; sem conexão: nó desligado ou firewall). Ele valida o `haproxy.cfg` (`haproxy -c`) antes de aplicar; ao mudar nós ou pesos e rodar de novo, **recarrega** o HAProxy (SIGHUP) sem recriar o container. Nos nós do suap_deploy use `SSL_ENABLED=false` e `TRUSTED_PROXIES=<ip do HAProxy>`. Para desfazer: `R) Reverter > Reverter HAProxy (Docker)` (ou `bash docker/haproxy-revert.sh`); o certificado em `/etc/ssl/suap/haproxy` nunca é apagado.

### MinIO (Object Storage)

> **Aviso:** a edição comunitária do MinIO não é mais mantida (repositório arquivado, sem imagens oficiais desde outubro de 2025), e o `suap-minio` usa uma imagem de maio de 2024, sem as correções de segurança posteriores. Em instalação nova, prefira NFS ou outro serviço compatível com S3. Detalhes e fontes em `docs/DEPLOYMENT.md`, seção 21.2.

O [MinIO](https://min.io/) é um servidor de object storage compatível com a API S3, utilizado pelo SUAP para armazenamento de arquivos de mídia e temporários. O script `docker/minio-setup.sh` delega para o projeto `suap-minio`, que fornece MinIO + Nginx como proxy.

| Propriedade | Valor |
|-------------|-------|
| Porta API S3 | `http://localhost:80` (via Nginx) |
| Porta Console | `http://localhost:9001` |
| Gerenciamento | Makefile (`make up`, `make stop`, `make status`, `make logs`, `make update`) |

O script:

1. Verifica Docker disponível
2. Clona o repositório `suap-minio` em `SUAP_MINIO_DIR` (padrão: `/opt/suap-minio`)
3. Garante que `make` está instalado
4. Configura `.env` do suap-minio (credenciais e URL de redirect)
5. Apresenta menu interativo de gerenciamento

Após iniciar, crie os buckets `media` e `temp` no console e configure o SUAP com as variáveis `AWS_S3_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID` e `AWS_SECRET_ACCESS_KEY`.

```bash
# Iniciar
suap-setup stack minio

# Ou usar diretamente no diretório do suap-minio:
cd $SUAP_MINIO_DIR
make up
make status
make logs
make stop
```

Para desfazer, use `R) Reverter > Reverter MinIO` (ou `bash docker/minio-revert.sh`). Remove os containers do suap-minio; volumes (dados), imagens e o diretório `SUAP_MINIO_DIR` (clone + `.env` com credenciais) só são apagados com confirmação.

### Stacks Docker Compose

Redis, PostgreSQL, Dockhand, Arcane (Manager e Agent) e HAProxy são gerenciados por Docker Compose. Cada um vive em `${DOCKER_STACKS_DIR:-/opt/docker}/<nome>/`:

| Arquivo | Conteúdo |
|---------|----------|
| `compose.yaml` | Gerado pelo script de setup (não edite; ele é reescrito a cada execução) |
| `.env` | Valores do stack (porta, imagem, senhas, chaves), permissão 600 |

- **Mudar configuração:** defina a variável (no ambiente, no `.env` do suap-setup ou no `.env` do stack) e rode o script de novo. A precedência é ambiente > `.env` do stack > padrão. O compose recria só o que mudou, mantendo os volumes.
- **Migração de `docker run`:** se existir um container com o mesmo nome criado antes por `docker run`, o script pede confirmação, remove o container e sobe o stack. Os volumes (`suap-redis-data`, `suap-postgres-data`, `dockhand_data`, `arcane-data`) são reaproveitados.
- **Gerenciar manualmente:** `cd /opt/docker/redis && docker compose --env-file .env ps` (substitua o nome do stack). Os stacks também aparecem no Arcane.
- **Base:** `DOCKER_STACKS_DIR` (padrão `/opt/docker`) é criada com sudo, se necessário, e fica com o dono do usuário.

### Redis (via Docker)

O script `docker/redis-setup.sh` sobe um Redis via Docker Compose (stack em `/opt/docker/redis/`), com a porta padrão `6379` exposta para acesso a partir de outras máquinas.

| Propriedade | Valor |
|-------------|-------|
| Container | `suap-redis` (`redis:7-alpine`, `restart: unless-stopped`) |
| Porta | `6379` (escuta em `0.0.0.0`) |
| Dados | volume `suap-redis-data` (AOF habilitado) |
| Autenticação | senha obrigatória (`requirepass`); solicitada ou gerada e guardada no `.env` do stack (modo 600) |
| Variáveis opcionais | `REDIS_DOCKER_PORT`, `REDIS_DOCKER_PASSWORD`, `REDIS_DOCKER_IMAGE` |

O script é idempotente (`docker compose up -d`): valores novos (ex.: porta) recriam o container mantendo o volume. Libere a porta no firewall se necessário. Para remover, use `R` no menu (ou `bash docker/redis-revert.sh`); o volume e o diretório do stack só são apagados com confirmação.

### PostgreSQL (via Docker)

O script `docker/postgres-setup.sh` sobe um PostgreSQL via Docker Compose (stack em `/opt/docker/postgres/`), com a porta padrão `5432` exposta para acesso a partir de outras máquinas.

| Propriedade | Valor |
|-------------|-------|
| Container | `suap-postgres` (`postgres:${POSTGRES_VERSION:-16}`, `restart: unless-stopped`) |
| Porta | `5432` (`listen_addresses='*'`) |
| Dados | volume `suap-postgres-data` |
| Banco/usuário | `suap` / `suap_app` (padrões; solicitados no wizard) |
| Autenticação | senha obrigatória; solicitada ou gerada e guardada no `.env` do stack (modo 600) |
| Ajuste | `bytea_output=escape` (compatível com o SUAP) |
| Variáveis opcionais | `POSTGRES_VERSION`, `POSTGRES_DOCKER_PORT`, `POSTGRES_DOCKER_DB`, `POSTGRES_DOCKER_USER`, `POSTGRES_DOCKER_PASSWORD`, `POSTGRES_DOCKER_IMAGE` |

Idempotente como o Redis (`POSTGRES_DB/USER/PASSWORD` só valem na primeira inicialização do volume). Diferença para a instalação nativa ("Instalar PostgreSQL", em Serviços no host): o banco é criado com a collation padrão da imagem (UTF-8), sem `pt_BR.UTF-8`. Para remover, use `R` no menu (ou `bash docker/postgres-revert.sh`); o volume e o diretório do stack só são apagados com confirmação.

## Configuração Nginx

### Instalação nativa (`nginx/suap`)

A configuração provê:

- Upstream com `least_conn` na porta 8000
- `client_max_body_size 100m`
- Servição de arquivos estáticos (`/opt/suap/deploy/static/`)
- Servição de arquivos de mídia (`/opt/suap/deploy/media/`)
- Páginas de erro customizadas (500, 502, 503, 504, 413)
- Servidor secundário na porta 8001
- Log customizado com tempos de requisição e upstream
- Buffers de proxy aumentados

O caminho de destino varia por distribuição:

| Distribuição | Destino |
|-------------|---------|
| Debian/Ubuntu | `/etc/nginx/sites-available/suap` + link em `sites-enabled` |
| Fedora/RHEL/Alma/Rocky | `/etc/nginx/conf.d/suap.conf` |
| Arch Linux | `/etc/nginx/conf.d/suap.conf` |

### Docker (`nginx/suap.docker`)

Mesma configuração, mas com upstream apontando para o nome do serviço Docker (`suap:8000`) em vez de `127.0.0.1:8000`.

## Testes

O projeto utiliza [bats-core](https://github.com/bats-core/bats-core) como framework de testes.
As dependências (bats-core, bats-support, bats-assert) são resolvidas automaticamente por `tests/run_tests.sh`: ele usa o `bats` do sistema se estiver instalado ou, caso contrário, baixa as dependências sob demanda para `tests/.cache/` na primeira execução. Não é necessário nenhum passo manual.

### Executar testes

```bash
./tests/run_tests.sh            # Unitários + propriedade + fumaça
./tests/run_tests.sh unit       # Apenas unitários
./tests/run_tests.sh property   # Apenas propriedade
./tests/run_tests.sh smoke      # Apenas fumaça
./tests/run_tests.sh integration # Apenas integração (requer Docker)
./tests/run_tests.sh all        # Todos
```

### Categorias de teste

| Diretório | Tipo | Descrição |
|-----------|------|-----------|
| `tests/unit/` | Unitários | Funções isoladas (wizard, detecção, roteamento) |
| `tests/property/` | Propriedade | Validação com inputs aleatórios (100+ iterações) |
| `tests/smoke/` | Fumaça | Validação estática de configs (nginx, compose, supervisor) |
| `tests/integration/` | Integração | Fluxos completos em containers Docker isolados |

### Propriedades verificadas

1. **Round-trip do .env** — escrever e carregar pares chave=valor preserva os valores
2. **Classificação de distribuição** — IDs de `/etc/os-release` e `uname` produzem caminhos corretos
3. **Roteamento do menu** — combinações opção + distro/OS geram caminho de script correto
4. **Idempotência** — segunda execução pula etapas com mensagens amarelas
5. **Idempotência do Dockhand** — re-execução não cria segundo container
6. **Round-trip do Wizard** — valores fornecidos ao wizard são preservados no .env
7. **Fallback de .env** — scripts individuais encerram com exit 1 quando .env não existe
8. **Mensagens verdes** — todos os scripts usam `msg_action()` para feedback visual
9. **Delegação Docker** — nenhum Dockerfile ou docker-compose existe em `docker/dev/` ou `docker/prod/`
10. **UID/GID www-data** — `ensure_www_data_uid_gid()` garante UID 33 e GID 33 (compatibilidade com suap_deploy)

## Estrutura do repositório

```
suap-setup/
├── .env                              # Variáveis centralizadas (clone git; na instalação por release: /etc/suap-setup/.env)
├── setup.sh                          # Wrapper principal (menu; equivale a `suap-setup menu`)
├── install.sh                        # Instalador da release (tarball)
├── bin/
│   └── suap-setup                    # Comando único (dispatcher)
├── completions/
│   └── suap-setup.bash               # Autocompletar do bash
├── scripts/
│   └── build-release.sh              # Gera tarball + SHA256SUMS (não vai no tarball)
├── .github/workflows/release.yml     # Tag vX.Y.Z → release com tarball, install.sh e SHA256SUMS
├── lib/
│   ├── common.sh                     # Funções utilitárias compartilhadas
│   ├── paths.sh                      # Resolução de .env, estado e versão
│   ├── release.sh                    # Download, verificação e troca de releases
│   ├── cmd-self-update.sh            # suap-setup self-update
│   └── cmd-config.sh                 # suap-setup config migrate
├── deb/                              # Debian/Ubuntu
│   ├── suap-dev.sh
│   ├── suap-prod.sh
│   ├── suap-update.sh
│   ├── install-redis.sh
│   ├── install-nginx.sh
│   └── install-postgres.sh
├── rpm/                              # Fedora/RHEL/CentOS/Alma/Rocky
│   ├── suap-dev.sh
│   ├── suap-prod.sh
│   ├── suap-update.sh
│   ├── install-redis.sh
│   └── install-nginx.sh
├── arch/                             # Arch/Manjaro/EndeavourOS
│   ├── suap-dev.sh
│   ├── suap-prod.sh
│   ├── suap-update.sh
│   ├── install-redis.sh
│   └── install-nginx.sh
├── macos/                            # macOS (apenas dev)
│   └── suap-dev.sh
├── docker/
│   ├── install-docker.sh             # Instalação do Docker
│   ├── install-docker-revert.sh      # Reversão da instalação do Docker
│   ├── dockhand-setup.sh             # Dockhand
│   ├── dockhand-revert.sh            # Reversão do Dockhand
│   ├── arcane-setup.sh               # Arcane (gerenciador Docker web)
│   ├── arcane-revert.sh              # Reversão do Arcane
│   ├── arcane-agent-setup.sh         # Arcane Agent (host remoto, modo Edge)
│   ├── arcane-agent-revert.sh        # Reversão do Arcane Agent
│   ├── haproxy-setup.sh              # HAProxy (balanceador do suap_deploy)
│   ├── haproxy-revert.sh             # Reversão do HAProxy
│   ├── minio-setup.sh               # Setup do MinIO (suap-minio)
│   ├── minio-revert.sh              # Reversão do MinIO
│   ├── redis-setup.sh               # Redis via Docker (porta 6379)
│   ├── redis-revert.sh              # Reversão do Redis Docker
│   ├── postgres-setup.sh            # PostgreSQL via Docker (porta 5432)
│   ├── postgres-revert.sh           # Reversão do PostgreSQL Docker
│   ├── README.md                     # Documentação da arquitetura de delegação
│   ├── dev/
│   │   ├── docker-setup.sh           # Delegação → suap (docker-compose.dev.yml)
│   │   └── docker-setup-revert.sh    # Reversão do ambiente dev Docker
│   └── prod/
│       ├── docker-setup.sh           # Delegação → suap_deploy (Makefile)
│       ├── suap-deploy.sh            # Atalho não interativo (build/up/down/update/check…)
│       ├── configure-node.sh         # Papel do nó (multi-servidor / multi-nó)
│       └── docker-setup-revert.sh    # Reversão do ambiente prod Docker
├── nginx/
│   ├── suap                          # Config para instalação nativa
│   └── suap.docker                   # Config para containers Docker
├── supervisor/
│   ├── suap.conf
│   ├── run_suap.sh
│   ├── celery_worker.conf
│   ├── run_celery_worker.sh
│   ├── celery_beat.conf
│   ├── run_celery_beat.sh
│   ├── celery_flower.conf
│   └── run_celery_flower.sh
├── tests/
│   ├── run_tests.sh
│   ├── unit/
│   ├── property/
│   ├── smoke/
│   ├── integration/
│   └── test_helper/
└── README.md
```

## Observações

- As versões compatíveis de **Python** são **3.12+** (ou a que o IFRN recomendar à época). O valor é configurável via `PYTHON_VERSION` no `.env`.
- As versões compatíveis de **PostgreSQL** são **16+** (ou a que o IFRN recomendar à época). O valor é configurável via `POSTGRES_VERSION` no `.env`.
- Scripts são **idempotentes**: etapas já concluídas são puladas com mensagens amarelas.
- **Halt em falhas críticas**: se a instalação de pacotes ou dependências Python falhar, o script encerra imediatamente.
- **Supervisorctl condicional**: `supervisorctl reread/update` só executa quando arquivos foram efetivamente copiados.
- **Remoção condicional do nginx default** (Debian): o link `sites-enabled/default` só é removido após a config do SUAP ser ativada.
- **Detecção inteligente de UV**: verifica `~/.cargo/bin/uv` e `~/.local/bin/uv` antes de baixar.
- **Docker auto-install**: se Docker não estiver disponível, os scripts Docker oferecem instalação automática.
- **Delegação Docker**: scripts Docker não mantêm Dockerfiles locais — delegam para repositórios upstream (suap para dev, suap_deploy para prod).
- **UID/GID 33 do www-data**: scripts de produção e atualização garantem que o usuário `www-data` possui UID/GID 33 para compatibilidade com volumes Docker do suap_deploy. Se outro usuário/grupo ocupa UID/GID 33, o script encerra com erro.
- **Variáveis de imagens Docker** (`SUAP_IMAGE`, `SUAP_PDF_IMAGE`, `SUAP_AI_IMAGE`) são solicitadas pelo wizard do suap-setup apenas para Docker dev ("SUAP dev (docker compose)") e só são gravadas no `.env` quando definidas. Para Docker prod ("SUAP prod (suap_deploy)"), essas variáveis são gerenciadas pelo `.env` do próprio suap_deploy (via `make setup`).
- As opções Docker funcionam em qualquer sistema com Docker, independente da distribuição.

## Licença

Este projeto é licenciado sob a [Apache License 2.0](LICENSE) (`SPDX-License-Identifier: Apache-2.0`): uso, cópia, modificação e distribuição são livres, inclusive por instituições de ensino, órgãos públicos, fundações de apoio e empresas contratadas, mantendo o aviso de licença e o arquivo [NOTICE](NOTICE).

O suap-setup **não inclui código do SUAP**: ele apenas clona o repositório informado em `SUAP_GIT_URL` e o opera. O licenciamento do SUAP é o do seu repositório de origem e não é alterado por este projeto. O mesmo vale para as demais ferramentas que os scripts instalam ou executam (Docker, Nginx, Supervisor, Redis, PostgreSQL, Arcane, MinIO etc.), cada uma sob a própria licença.

As versões publicadas até a `v1.1.8` foram distribuídas sob a PolyForm Noncommercial License 1.0.0; a Apache-2.0 vale a partir da primeira release posterior a elas.
