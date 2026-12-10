#!/bin/bash
# ===========================================================================
# One-line Linkiir Docker install for your own Kafka broker, published at
# https://download.linkiir.com/grid-docker-external.sh:
#
#   /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-docker-external.sh)"
#
# A wrapper, so the install logic lives in one place: it fetches grid-docker.sh
# and runs it with LINKIIR_VARIANT=external. That installs the bundle without
# Kafka; linkiirctl install then asks for the broker details and tests the
# connection before starting Linkiir.
#
# Running grid-docker.sh with `bash -c`, not through a pipe, keeps stdin on the
# terminal so those prompts work. Other settings (LINKIIR_VERSION,
# LINKIIR_DIR) pass through from the environment.
# ===========================================================================
set -euo pipefail

INSTALLER_URL="https://download.linkiir.com/grid-docker.sh"

installer="$(curl -fsSL "$INSTALLER_URL")" || {
    printf 'ERROR: Could not download the Linkiir installer from %s\n' "$INSTALLER_URL" >&2
    exit 1
}

LINKIIR_VARIANT=external exec /bin/bash -c "$installer"
