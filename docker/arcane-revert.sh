#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -u

# docker/arcane-revert.sh - Reverte docker/arcane-setup.sh
# Derruba o stack Compose (Arcane). O volume arcane-data, a imagem e o diretório do
# stack (${DOCKER_STACKS_DIR:-/opt/docker}/arcane, que guarda segredos) só são removidos com confirmação; o
# diretório é preservado enquanto o volume existir. Também trata containers
# criados antes por 'docker run'.
# Suporta REVERT_DRY_RUN=1 e REVERT_ASSUME_YES=1.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

if [ -f "${SUAP_SETUP_ENV_FILE}" ]; then
  load_env_file "${SUAP_SETUP_ENV_FILE}"
fi

IMAGE_NAME="${ARCANE_IMAGE:-ghcr.io/getarcaneapp/manager:latest}"
stack_revert "arcane" "suap-arcane" "arcane" "arcane-data" "${IMAGE_NAME}"

msg_action "Reversão do Arcane concluída."
