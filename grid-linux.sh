#!/bin/bash
# ===========================================================================
# One-line native Linux install of Linkiir, published at
# https://download.linkiir.com/grid-linux.sh:
#
#   sudo /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-linux.sh)"
#
# Checks the host can run the native package (Linux, x64, systemd, glibc
# 2.38+), installs git if it is missing (the Grid needs it), downloads the
# package from the latest GitHub release, checks it
# against the release's SHA256SUMS, and runs the package's own install.sh,
# which installs Linkiir as systemd services under /opt/linkiir, /etc/linkiir,
# /var/lib/linkiir and /var/log/linkiir.
#
# Run it with `bash -c "$(curl ...)"`, not `curl ... | bash`: piping takes
# over stdin, and install.sh prompts for external broker details. The script
# reattaches /dev/tty when it can, so the pipe form still works from an
# interactive shell.
#
# Settings, all optional, passed as environment variables after sudo (sudo
# drops variables set before it):
#   LINKIIR_VARIANT=kafka|external   kafka (default) bundles Kafka for
#                                    DEV/TEST; external connects to your own.
#                                    Users get external from
#                                    grid-linux-external.sh rather than
#                                    setting this.
#   LINKIIR_VERSION=1.3.0            default: the latest release
#
# A host that fails a check is pointed at the Docker install instead.
# ===========================================================================
set -euo pipefail

REPO="Linkiir/linkiir-releases"
VARIANT="${LINKIIR_VARIANT:-kafka}"
GLIBC_MIN="2.38"
DOCKER_DOCS="https://help.linkiir.com/docs/administration/installation/docker"

# The command to suggest in messages: the external variant has its own URL.
if [ "$VARIANT" = "external" ]; then
    INSTALL_CMD='sudo /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-linux-external.sh)"'
else
    INSTALL_CMD='sudo /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-linux.sh)"'
fi

say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
use_docker() { die "$1
  Install with Docker instead: $DOCKER_DOCS"; }

case "$VARIANT" in
    kafka)    QUEUE=bundled-kafka ;;
    external) QUEUE=external ;;
    *) die "LINKIIR_VARIANT must be kafka or external, not '$VARIANT'." ;;
esac

# --- Host checks -----------------------------------------------------------
# All before the download, so an unsuitable host costs nothing.

[ "$(uname -s)" = "Linux" ] || use_docker "The native package is for Linux only."
case "$(uname -m)" in
    x86_64|amd64) ;;
    *) use_docker "The native package is x64 only; this machine is $(uname -m)." ;;
esac
[ "$(id -u)" -eq 0 ] || die "Run the install as root:
    $INSTALL_CMD"
# /run/systemd/system exists only when systemd is the running init, which
# rules out containers and WSL setups where systemctl is installed but idle.
command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] ||
    use_docker "The native package needs systemd, and this host is not running it."

glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{ print $2 }')" || true
[ -n "$glibc" ] || use_docker "The native package needs glibc, and this host does not use it."
# sort -V puts the lower version first: if that is not the minimum, glibc is older.
if [ "$(printf '%s\n%s\n' "$GLIBC_MIN" "$glibc" | sort -V | head -1)" != "$GLIBC_MIN" ]; then
    use_docker "The native package needs glibc $GLIBC_MIN or later; this host has $glibc."
fi

command -v curl >/dev/null 2>&1 || die "curl is required."
command -v tar >/dev/null 2>&1 || die "tar is required."

# A Docker install also lives in /opt/linkiir, and this installer would copy
# over it. The two cannot run side by side anyway: both want port 8080.
if [ -f /opt/linkiir/compose.yaml ]; then
    die "A Docker install of Linkiir is on this machine (/opt/linkiir). Uninstall it before installing natively."
fi
if [ -f /etc/linkiir/config.ini ]; then
    die "Linkiir is already installed on this machine. To upgrade it, follow https://help.linkiir.com/docs/administration/upgrades"
fi

# The Grid needs git: each user's edits live in their own git clone of a
# project, so without it no project's workflows open. The native package does
# not ship git, and install.sh up to 1.3.0 only warns when it is missing, which
# scrolls past unread. Install it here, after the checks that can still refuse
# the host, so a refused host is left untouched.
if ! command -v git >/dev/null 2>&1; then
    say "Installing git (Linkiir Grid needs it)"
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git || true
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q git || true
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q git || true
    elif command -v zypper >/dev/null 2>&1; then
        zypper --non-interactive --quiet install git || true
    fi
    command -v git >/dev/null 2>&1 || die "git is required and could not be installed.
  Install git with your package manager, then run the install again:
    $INSTALL_CMD"
fi

# --- Version ---------------------------------------------------------------
# releases/latest redirects to releases/tag/v<version>. Following the redirect
# avoids the GitHub API and its rate limit.

VERSION="${LINKIIR_VERSION:-}"
if [ -z "$VERSION" ]; then
    latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
        "https://github.com/$REPO/releases/latest")" ||
        die "Could not look up the latest Linkiir release."
    VERSION="${latest##*/v}"
fi
case "$VERSION" in
    [0-9]*.[0-9]*.[0-9]*) ;;
    *) die "Could not work out the Linkiir version (got '$VERSION')." ;;
esac

# --- Download and verify ---------------------------------------------------
# Work under /var/tmp, not /tmp: /tmp is often a small RAM disk, and the
# unpacked kafka package is several hundred MB. install.sh copies what it
# needs into /opt/linkiir, so the work directory is removed afterwards.

NAME="linkiir-$VERSION-linux-x64-$VARIANT"
BASE="https://github.com/$REPO/releases/download/v$VERSION"
TMP="$(mktemp -d /var/tmp/linkiir-install.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

say "Downloading Linkiir $VERSION ($VARIANT)"
curl -fL --progress-bar -o "$TMP/$NAME.tar.gz" "$BASE/$NAME.tar.gz" ||
    die "Download failed: $BASE/$NAME.tar.gz"
curl -fsSL -o "$TMP/SHA256SUMS" "$BASE/SHA256SUMS" ||
    die "Could not download the release checksums."

expected="$(awk -v f="$NAME.tar.gz" '$2 == f || $2 == "*" f { print $1 }' "$TMP/SHA256SUMS")"
[ -n "$expected" ] || die "$NAME.tar.gz is not listed in the release checksums."
actual="$(sha256sum "$TMP/$NAME.tar.gz" | awk '{ print $1 }')"
[ "$actual" = "$expected" ] || die "Checksum mismatch for $NAME.tar.gz. The download is incomplete or altered."

say "Unpacking"
mkdir "$TMP/pkg"
tar xzf "$TMP/$NAME.tar.gz" -C "$TMP/pkg" --strip-components=1
rm -f "$TMP/$NAME.tar.gz"
[ -x "$TMP/pkg/install.sh" ] || die "$NAME.tar.gz has no install.sh. The package is incomplete."

# --- Install ---------------------------------------------------------------
# --queue answers install.sh's queue-mode question with this package's own
# broker. For external it still prompts for the broker details, so stdin has
# to be the terminal.

if (exec </dev/tty) 2>/dev/null; then
    "$TMP/pkg/install.sh" --queue "$QUEUE" </dev/tty
else
    "$TMP/pkg/install.sh" --queue "$QUEUE"
fi
