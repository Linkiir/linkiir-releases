#!/bin/bash
# ===========================================================================
# One-line Linkiir Docker install, published at
# https://download.linkiir.com/grid-docker.sh:
#
#   /bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-docker.sh)"
#
# Downloads the Docker bundle for this machine's architecture from the latest
# GitHub release, checks it against the release's SHA256SUMS, unpacks it into
# a fixed directory, and runs `linkiirctl install`.
#
# Run it with `bash -c "$(curl ...)"`, not `curl ... | bash`: piping takes
# over stdin, and linkiirctl only prompts for external broker details when
# stdin is a terminal. The script reattaches /dev/tty when it can, so the
# pipe form still works from an interactive shell.
#
# Settings, all optional, passed as environment variables:
#   LINKIIR_VARIANT=kafka|external   kafka (default) bundles Kafka for
#                                    DEV/TEST; external connects to your own.
#                                    Users get external from grid-docker-external.sh
#                                    rather than setting this.
#   LINKIIR_VERSION=1.3.0            default: the latest release
#   LINKIIR_DIR=/path                default: /opt/linkiir
#   LINKIIR_DOWNLOAD_ONLY=1          unpack but do not run linkiirctl install
#
# On Linux, Docker often needs root. Run the command with sudo, putting any
# settings after it (sudo drops variables set before it):
#   sudo LINKIIR_DIR=/srv/linkiir /bin/bash -c "$(curl -fsSL ...)"
#
# The directory is always /opt/linkiir, so docs and support have one path.
# Without root, the script creates it with sudo (one password prompt, as
# Homebrew does for /opt/homebrew) and hands it to the user, so the install
# and everyday linkiirctl commands then run without sudo.
#
# /opt/linkiir is also the native Linux install's program folder, and the
# native uninstall deletes it. The script therefore refuses to run on a host
# with a native install (/etc/linkiir). The two cannot run side by side
# anyway: both want port 8080.
#
# The directory has no version in its name: an offline upgrade extracts the
# next bundle over the same directory, next to the .env it keeps.
# ===========================================================================
set -euo pipefail

REPO="Linkiir/linkiir-releases"
VARIANT="${LINKIIR_VARIANT:-kafka}"
# The command to suggest in messages: the external variant has its own URL,
# grid-docker-external.sh, a wrapper that sets LINKIIR_VARIANT=external.
if [ "$VARIANT" = "external" ]; then
    INSTALL_CMD='/bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-docker-external.sh)"'
else
    INSTALL_CMD='/bin/bash -c "$(curl -fsSL https://download.linkiir.com/grid-docker.sh)"'
fi

DIR="${LINKIIR_DIR:-/opt/linkiir}"
if [ "$(id -u)" -eq 0 ]; then
    CTL="sudo ./scripts/linkiirctl"
else
    CTL="./scripts/linkiirctl"
fi

say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

case "$VARIANT" in
    kafka|external) ;;
    *) die "LINKIIR_VARIANT must be kafka or external, not '$VARIANT'." ;;
esac

# --- Prerequisites ---------------------------------------------------------

command -v curl >/dev/null 2>&1 || die "curl is required."
command -v tar >/dev/null 2>&1 || die "tar is required."
command -v docker >/dev/null 2>&1 ||
    die "Docker is not installed. Install Docker Desktop or Docker Engine, then run this again."
if ! docker_err="$(docker info 2>&1 >/dev/null)"; then
    case "$docker_err" in
        *"permission denied"*|*"Permission denied"*)
            die "This user cannot reach Docker. Run the install with sudo:
    sudo $INSTALL_CMD
  or add yourself to the docker group, log out and back in, and run it again:
    sudo usermod -aG docker \$USER" ;;
        *)
            die "Docker is not running. Start Docker, then run this again." ;;
    esac
fi
docker compose version >/dev/null 2>&1 ||
    die "The Docker Compose plugin is missing. Install it, then run this again."

if [ -e /etc/linkiir ]; then
    die "A native Linkiir install is on this machine (/etc/linkiir). Uninstall it before installing with Docker."
fi
if [ -f "$DIR/.env" ]; then
    die "Linkiir is already installed in $DIR. To upgrade it, follow https://help.linkiir.com/docs/administration/upgrades"
fi

# --- Install directory -----------------------------------------------------
# Created before the download, so a refused sudo costs nothing.

if [ ! -d "$DIR" ] && ! mkdir -p "$DIR" 2>/dev/null; then
    if [ "$(id -u)" -eq 0 ]; then
        die "Could not create $DIR."
    else
        command -v sudo >/dev/null 2>&1 ||
            die "Creating $DIR needs root, and sudo is not available. Run this as root."
        say "Creating $DIR (sudo may ask for your password)"
        sudo mkdir -p "$DIR" && sudo chown "$(id -u):$(id -g)" "$DIR" ||
            die "Could not create $DIR."
    fi
fi
[ -w "$DIR" ] || die "$DIR exists but this user cannot write to it."

# --- Architecture ----------------------------------------------------------
# Ask the Docker daemon, not uname: the image has to match the daemon, and a
# terminal running under Rosetta reports x86_64 on Apple Silicon.

arch="$(docker version --format '{{.Server.Arch}}' 2>/dev/null || uname -m)"
case "$arch" in
    amd64|x86_64)  ARCH=amd64 ;;
    arm64|aarch64) ARCH=arm64 ;;
    *) die "No Linkiir Docker bundle for the $arch architecture." ;;
esac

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

NAME="linkiir-$VERSION-linux-docker-$VARIANT-$ARCH"
BASE="https://github.com/$REPO/releases/download/v$VERSION"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Downloading Linkiir $VERSION ($VARIANT, $ARCH)"
curl -fL --progress-bar -o "$TMP/$NAME.tar.gz" "$BASE/$NAME.tar.gz" ||
    die "Download failed: $BASE/$NAME.tar.gz"
curl -fsSL -o "$TMP/SHA256SUMS" "$BASE/SHA256SUMS" ||
    die "Could not download the release checksums."

expected="$(awk -v f="$NAME.tar.gz" '$2 == f || $2 == "*" f { print $1 }' "$TMP/SHA256SUMS")"
[ -n "$expected" ] || die "$NAME.tar.gz is not listed in the release checksums."
if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "$TMP/$NAME.tar.gz" | awk '{ print $1 }')"
else
    actual="$(shasum -a 256 "$TMP/$NAME.tar.gz" | awk '{ print $1 }')"
fi
[ "$actual" = "$expected" ] || die "Checksum mismatch for $NAME.tar.gz. The download is incomplete or altered."

# --- Unpack ----------------------------------------------------------------

say "Unpacking into $DIR"
tar xzf "$TMP/$NAME.tar.gz" -C "$DIR" --strip-components=1

if [ "${LINKIIR_DOWNLOAD_ONLY:-0}" = "1" ]; then
    say "Unpacked. To install, run: cd \"$DIR\" && $CTL install"
    exit 0
fi

# --- Install ---------------------------------------------------------------

cd "$DIR"
if (exec </dev/tty) 2>/dev/null; then
    ./scripts/linkiirctl install </dev/tty
else
    ./scripts/linkiirctl install
fi

echo
echo "  Linkiir is installed in $DIR"
echo "  Manage it from there with $CTL (status, logs, doctor, restart)."
