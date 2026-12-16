#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
set -u
# rpm/suap-update.sh - Atualização do SUAP em ambiente de produção (Fedora/RHEL/CentOS/AlmaLinux/Rocky)
# Lógica compartilhada em lib/update-common.sh.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && cd .. && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"
source "${SCRIPT_DIR}/lib/update-common.sh"
export DISTRO_TYPE="rpm"
suap_update_main "$@"
