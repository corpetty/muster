#!/usr/bin/env bash
# Launch one seeded Muster demo peer from the public AppImage.
#
# The two-party Safe+FROST demo needs each participant's in-app account to BE a real
# anvil Safe owner (anvil accounts 0/1/2), so its auto-signed approval settles on
# chain (module/nim-lib/muster_module.nim: MUSTER_DEV_SECP_KEY seeds the keystore on
# first mint; the Safe's owners are hardcoded to anvil 0/1/2). This wrapper sets that
# env for you and launches the AppImage. See docs/two-party-demo-runbook.md.
#
# Usage:
#   scripts/demo-peer.sh alice                 # seed as anvil owner 0, real $HOME
#   scripts/demo-peer.sh bob   --isolate       # seed as owner 1, isolated $HOME
#   scripts/demo-peer.sh carol                 # seed as owner 2
#   scripts/demo-peer.sh alice --appimage /path/to/Muster-0.3.0-Basecamp-0.3.2-linux-x86_64.AppImage
#
#   --isolate      run under a per-role $HOME (…/.cache/muster-demo/<role>) so TWO
#                  peers on ONE machine get separate basecamp data dirs + identities.
#                  Omit on a two-machine demo (each machine already has its own $HOME).
#   --appimage P   AppImage path (default: the newest Muster-*-linux-x86_64.AppImage in
#                  <repo>/.run/appimage/ — `make appimage` — then in ~/Downloads/, where the
#                  release download lands; see RELEASING.md).
#   --fresh        wipe this role's isolated $HOME first (start from a clean identity).
#
# The FROST/threshold track needs NO seeding and NO anvil — any two peers who join the
# same room ARE the roster. Seeding only matters for the on-chain Safe settle. You can
# still run this wrapper for a FROST-only peer; the unused key just seeds an identity.
set -euo pipefail

ROLE="${1:-}"; shift || true
ISOLATE=0; FRESH=0
REPO="$(cd "$(dirname "$0")/.." && pwd)"
APPIMAGE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --isolate) ISOLATE=1 ;;
    --fresh)   FRESH=1 ;;
    --appimage) APPIMAGE="$2"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

# anvil deterministic accounts 0/1/2 — the anvil Safe's owner set (infra/anvil/devnet.sh).
case "$ROLE" in
  alice) KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 ;; # owner 0  0xf39Fd6…2266
  bob)   KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d ;; # owner 1  0x709797…79C8
  carol) KEY=0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a ;; # owner 2  0x3C44Cd…93BC
  *) echo "usage: $0 <alice|bob|carol> [--isolate] [--fresh] [--appimage PATH]" >&2; exit 2 ;;
esac

# The release AppImage (RELEASING.md): a local build first, then a downloaded one.
if [ -z "$APPIMAGE" ]; then
  APPIMAGE=$(ls -t "$REPO"/.run/appimage/Muster-*-linux-x86_64.AppImage "$HOME"/Downloads/Muster-*-linux-x86_64.AppImage 2>/dev/null | head -1 || true)
fi
if [ -z "$APPIMAGE" ] || [ ! -e "$APPIMAGE" ]; then
  echo "AppImage not found${APPIMAGE:+: $APPIMAGE}" >&2
  echo "download Muster-<version>-Basecamp-<tag>-linux-x86_64.AppImage from" >&2
  echo "  https://github.com/corpetty/muster/releases/latest  (into ~/Downloads)" >&2
  echo "or build it: make appimage   …or pass --appimage PATH." >&2
  exit 1
fi
echo "→ AppImage: $(readlink -f "$APPIMAGE")"

export MUSTER_DEV_SECP_KEY="$KEY"
export MUSTER_KEY_PASSPHRASE="muster-demo"      # stable dev passphrase for the keyfile
# The demo approves with that seeded key and reads the anvil chain through MUSTER_RPC. The
# release AppImage also carries the platform's keystore_module and eth_rpc_module, which
# muster prefers under Basecamp (exo-d4d); keep it on its own key and URL for the demo.
export MUSTER_KEYSTORE_BACKEND=off
export MUSTER_EVM_CHAINS=url
export MUSTER_RPC="${MUSTER_RPC:-http://127.0.0.1:8545}"
# the runner is Basecamp (exo-c67): read chains at MUSTER_RPC, not the device's chain settings
export MUSTER_EVM_CHAINS="${MUSTER_EVM_CHAINS:-url}"
export APPIMAGE_EXTRACT_AND_RUN=1
# Scale the whole UI up so text is legible in a screen recording. muster sizes text in
# font.pixelSize (from the Logos theme), which QT_SCALE_FACTOR scales (unlike QT_FONT_DPI,
# which only affects point sizes). Override with MUSTER_SCALE=1.0 to disable, or a bigger
# number for a tighter crop. Applies to the whole process tree incl. the ui-host view.
export QT_SCALE_FACTOR="${MUSTER_SCALE:-1.4}"

if [ "$ISOLATE" = "1" ]; then
  export HOME="${XDG_CACHE_HOME:-$HOME/.cache}/muster-demo/$ROLE"
  [ "$FRESH" = "1" ] && rm -rf "$HOME"
  mkdir -p "$HOME"
  echo "→ $ROLE : isolated HOME=$HOME"
fi

# --fresh wipes this peer's HOME (identity, contacts, dismissed-invite list). But the
# invites themselves live in the Waku store keyed to this peer's (deterministic) inbox,
# so the store re-delivers every invite from earlier test runs on the next launch —
# and --fresh just cleared the local record of dismissing them. So on --fresh, tell the
# module to ignore invites older than ~10 min: the pile from prior runs disappears,
# while an invite sent during THIS session still shows. (No effect without --fresh.)
if [ "$FRESH" = "1" ]; then
  export MUSTER_INVITES_SINCE="$(( $(date +%s) - 600 ))"
fi

# Private AppImage extraction dir. APPIMAGE_EXTRACT_AND_RUN unpacks to
# $TMPDIR/appimage_extracted_<hash> under a FIXED name; sharing the global /tmp meant a
# partial extraction left by a killed launch (or another user's run) blocked the next
# with "fopen error: Permission denied / Failed to extract AppImage". Give each peer its
# own dir under $HOME so they never collide — and --isolate --fresh wipes it clean with
# the rest of the identity.
export TMPDIR="$HOME/.cache/muster-appimage-tmp"
mkdir -p "$TMPDIR"

# The seed (MUSTER_DEV_SECP_KEY) is honoured ONLY when minting a fresh keyfile. If one
# already exists for this $HOME, this peer keeps its OLD identity — so it won't be the
# anvil owner (the Safe on-chain settle then can't work), and if that keyfile was minted
# with a different passphrase it won't even open ("account not loaded" in the Account
# view). Warn loudly and point at the fix rather than let the demo dead-end.
ksdir="$HOME/.local/share/Logos/LogosBasecamp/module_data/muster_module"
if [ "$FRESH" != "1" ] && compgen -G "$ksdir/*/identity.mks" >/dev/null 2>&1; then
  echo "⚠ existing keystore under $ksdir — the anvil-owner seed will NOT apply to it." >&2
  echo "  This peer keeps its previous identity; if that keyfile's passphrase differs you'll" >&2
  echo "  see 'account not loaded'. For a clean seeded run:  re-run with  --isolate --fresh" >&2
  echo "  (or: rm -rf \"$ksdir\" and relaunch)." >&2
fi

echo "→ $ROLE : seeded as anvil owner (MUSTER_DEV_SECP_KEY set), launching AppImage"
echo "  RPC defaults to http://127.0.0.1:8545 (local anvil). For a two-machine Safe"
echo "  settle, set MUSTER_RPC=http://<anvil host>:8545, or Settings → Advanced → RPC endpoint."
exec "$APPIMAGE"
