#!/usr/bin/env bash
# What CI caches, kept small (exo-44f).
#
# The repository's Actions cache is capped at 10 GB and evicts the least recently used entry
# past it. On 2026-12-04 two cargo target caches (4.0 and 2.6 GB) and two LEZ zone caches
# (0.8 GB each) pushed out the Nim compile cache, and checks.yml's suite compiled every test
# from scratch: 2 h instead of 8–20 min. So a cache holds only what a later run reuses:
#
#   prune-target <target-dir>...  a cargo target dir down to its dependencies' artifacts: no
#                                 incremental state, no workspace test or bin executables
#                                 (relinked in seconds, and the largest files there), no
#                                 object files a build script already archived into a lib.
#   prune-zone <lez-dir>          a LEZ checkout's target down to the two binaries
#                                 infra/lez/localnet.sh runs; it skips the build when both exist.
#   size <path>...                each path's size, and the whole set as actions/cache would
#                                 upload it (tar | zstd -T0 --long=30, its own compression).
#   drop-superseded <prefix> <key>
#                                 delete main's other caches under <prefix> once <key> is saved
#                                 there: a cache keyed on sources (nimcache-) would otherwise
#                                 leave one entry per merge until eviction took something else.
#                                 Needs GH_TOKEN with actions: write; deletes nothing unless
#                                 <key> is listed.
set -euo pipefail

human() { numfmt --to=iec --suffix=B "$1"; }

prune_target() {
  local t p before after
  for t in "$@"; do
    [ -d "$t" ] || { echo "prune-target: no $t, nothing to do"; continue; }
    before=$(du -sb "$t" | cut -f1)
    for p in "$t"/*/; do
      p=${p%/}
      [ -d "$p/deps" ] || continue       # a profile dir (debug, release); not tmp or a guest's
      rm -rf "$p/incremental"
      # Workspace test and bin executables: a dependency never leaves one in deps/, its
      # libraries are lib*.rlib/.rmeta/.so. Cargo sees the output gone and relinks it.
      find "$p" "$p/deps" -maxdepth 1 -type f -perm -u+x ! -name '*.*' -delete
      # cc's object files: the build script archived them into a lib*.a beside them, which
      # is what gets linked; cargo reruns a build script on its inputs, never on out/.
      [ -d "$p/build" ] && find "$p/build" -path '*/out/*' -type f -name '*.o' -delete
    done
    after=$(du -sb "$t" | cut -f1)
    echo "prune-target $t: $(human "$before") -> $(human "$after")"
  done
}

prune_zone() {
  local d=$1 t=$1/target before after
  [ -d "$t" ] || { echo "prune-zone: no $t, nothing to do"; return 0; }
  before=$(du -sb "$d" | cut -f1)
  find "$t" -mindepth 1 -maxdepth 1 ! -name release -exec rm -rf {} +
  [ -d "$t/release" ] && find "$t/release" -mindepth 1 -maxdepth 1 \
    ! -name sequencer_service ! -name wallet -exec rm -rf {} +
  after=$(du -sb "$d" | cut -f1)
  echo "prune-zone $d: $(human "$before") -> $(human "$after")"
}

size() {
  local p have=()
  for p in "$@"; do
    if [ -e "$p" ]; then du -sh "$p"; have+=("$p"); else echo "(absent) $p"; fi
  done
  [ ${#have[@]} -gt 0 ] || return 0
  echo "as uploaded (zstd -T0 --long=30): $(human "$(tar -cPf - "${have[@]}" 2>/dev/null \
    | zstd -T0 --long=30 -q -c | wc -c)")"
}

drop_superseded() {
  local prefix=$1 keep=$2 repo=${GITHUB_REPOSITORY:?} ref=${CACHE_REF:-refs/heads/main} rows id key bytes
  case $keep in "$prefix"*) ;; *) echo "drop-superseded: $keep is not under $prefix" >&2; return 1 ;; esac
  # housekeeping: a failure here warns and never fails the job
  rows=$(gh cache list -R "$repo" --ref "$ref" --key "$prefix" -L 100 \
    --json id,key,sizeInBytes -q '.[] | "\(.id) \(.key) \(.sizeInBytes)"') \
    || { echo "::warning::drop-superseded: could not list the $prefix caches; nothing dropped"; return 0; }
  if ! awk '{print $2}' <<<"$rows" | grep -qxF "$keep"; then
    echo "::warning::drop-superseded: $keep is not listed on $ref yet; nothing dropped"
    return 0
  fi
  while read -r id key bytes; do
    [ -n "$id" ] && [ "$key" != "$keep" ] || continue
    case $key in "$prefix"*) ;; *) continue ;; esac
    echo "dropping $key ($(human "$bytes")), superseded by $keep"
    gh cache delete "$id" -R "$repo" || echo "::warning::could not delete $key"
  done <<<"$rows"
}

cmd=${1:-}; shift || true
case $cmd in
  prune-target) prune_target "$@" ;;
  prune-zone) [ $# -eq 1 ] || { echo "usage: $0 prune-zone <lez-dir>" >&2; exit 2; }; prune_zone "$1" ;;
  size) size "$@" ;;
  drop-superseded) [ $# -eq 2 ] || { echo "usage: $0 drop-superseded <prefix> <key>" >&2; exit 2; }
    drop_superseded "$1" "$2" ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2 ;;
esac
