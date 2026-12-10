#!/bin/bash
# ===========================================================================
# One-line native Linux install of Linkiir for your own Kafka broker,
# published at https://download.linkiir.com/grid-linux-external.sh:
#
#   sudo /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-linux-external.sh)"
#
# A wrapper, so the install logic lives in one place: it fetches
# grid-linux.sh and runs it with LINKIIR_VARIANT=external. That installs
# the package without Kafka; its install.sh then asks for the broker details
# and tests the connection before starting Linkiir.
#
# Running grid-linux.sh with `bash -c`, not through a pipe, keeps stdin on
# the terminal so those prompts work. LINKIIR_VERSION passes through from the
# environment.
# ===========================================================================
set -euo pipefail

INSTALLER_URL="https://download.linkiir.com/grid-linux.sh"

installer="$(curl -fsSL "$INSTALLER_URL")" || {
    printf 'ERROR: Could not download the Linkiir installer from %s\n' "$INSTALLER_URL" >&2
    exit 1
}

LINKIIR_VARIANT=external exec /bin/bash -c "$installer"
