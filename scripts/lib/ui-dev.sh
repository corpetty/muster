# shellcheck shell=bash
# A dev runner: an existing runner's compiled code with THIS tree's QML (exo-720.2).
# Sourced by scripts/ui-screenshot.sh; never executed.
#
# The runner is Basecamp 0.4.0's standalone mode (exo-c67; the release AppImage's AppRun since exo-6f0): `LogosBasecamp --module
# <install root> --modules-dir <its dependencies>`, the view loaded from the install root's
# plugins/muster_ui (qml/Main.qml beside muster_ui_backend_plugin.so). So a QML-only change
# needs no `make build`: copy that plugin dir, this tree's ui/src/qml in its qml/, into an
# install root of our own, and launch the same Basecamp on it with the runner's own
# dependencies. Valid only while the runner's compiled half (the .rep, the C++ backend,
# muster_module) matches this tree; the caller checks that (ui_dev_check). CLAUDE.md: reuse
# a runner when the change touches nothing compiled into it.
#
#   ui_dev_runner <base runner dir> <out dir> [view.qml]
#     → <out dir>/bin/muster-ui, a drop-in $RUNNER. With a view (a file under
#       ui/tests/gallery/), that file is the plugin's view instead of Main.qml:
#       Recorder.qml wraps Main.qml and writes snapshots to <out dir>/plugin/qml/snapshots/;
#       Census.qml shows each design-system control (exo-720.1).

# ui_dev_resolve <base runner dir> — echo "<LogosBasecamp> <modules dir> <plugin dir>",
# read from the runner's launcher (bin/muster-ui).
ui_dev_resolve() {
  local base="$1" w
  w="$base/bin/muster-ui"
  [ -f "$w" ] || { echo "ui_dev_resolve: no $w" >&2; return 1; }
  python3 - "$w" <<'EOF'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'exec\s+(\S+/(?:bin/LogosBasecamp|AppRun))\s+\\?\s*--module\s+(\S+)\s+--modules-dir\s+(\S+)', t)
if not m:
    sys.exit("ui_dev_resolve: cannot read the Basecamp launch line from " + sys.argv[1])
print(m.group(1), m.group(3), m.group(2) + "/plugins/muster_ui")
EOF
}

# ui_design_system — echo the directory holding the Logos design system's QML (Logos/Theme,
# Logos/Controls) at the rev Basecamp 0.4.0 compiles in (infra/basecamp/release-0.4.0.env):
# neither the release nor the runner has a copy on disk. Fetched once into a cache.
ui_design_system() {
  local root rev cache
  root="$(git rev-parse --show-toplevel)"
  rev=$(sed -n 's/^BASECAMP_DESIGN_SYSTEM_REV=//p' "$root/infra/basecamp/release-0.4.0.env")
  cache="${XDG_CACHE_HOME:-$HOME/.cache}/muster/logos-design-system-$rev"
  if [ ! -f "$cache/src/qml/Logos/Controls/qmldir" ]; then
    rm -rf "$cache"; mkdir -p "$(dirname "$cache")"
    { git clone -q https://github.com/logos-co/logos-design-system "$cache" &&
      git -C "$cache" checkout -q "$rev"; } >/dev/null 2>&1 || rm -rf "$cache"
  fi
  [ -f "$cache/src/qml/Logos/Controls/qmldir" ] || { echo "ui_design_system: could not fetch logos-design-system $rev" >&2; return 1; }
  echo "$cache/src/qml"
}

ui_dev_runner() {
  local base out view="${3:-}" app mods plugin root f
  base="$(realpath "$1")"; out="$(realpath -m "$2")"
  root="$(git rev-parse --show-toplevel)"
  read -r app mods plugin < <(ui_dev_resolve "$base") || return 1
  rm -rf "$out/plugin" "$out/install" "$out/bin"
  # The plugin dir lives inside the install root, and its QML is copied, never linked:
  # Basecamp's sandbox refuses a view file that resolves outside the install root.
  # <out dir>/plugin points at it, where the recorder's snapshots are read.
  local dir="$out/install/plugins/muster_ui"
  mkdir -p "$dir/qml/snapshots" "$dir/qml/census" "$out/bin" "$out/install/modules"
  ln -s "$dir" "$out/plugin"
  for f in "$plugin"/*; do
    case "$(basename "$f")" in
      qml|metadata.json) ;;
      *) ln -s "$f" "$dir/$(basename "$f")" ;;
    esac
  done
  # this tree's qmldir when it ships one (it declares MusterStyle), else the builder's
  # generated one (one per-module URI, mkLogosQmlModule); then this tree's QML and its
  # asset directories (fonts/, icons/)
  if [ -f "$root/ui/src/qml/qmldir" ]; then cp "$root/ui/src/qml/qmldir" "$dir/qml/qmldir"
  else cp "$plugin/qml/qmldir" "$dir/qml/qmldir"; fi
  cp "$root"/ui/src/qml/*.qml "$dir/qml/"
  for f in "$root"/ui/src/qml/*/; do [ -d "$f" ] && cp -r "${f%/}" "$dir/qml/"; done
  if [ -n "$view" ]; then
    cp "$(realpath "$view")" "$dir/qml/$(basename "$view")"
    cp "$root/ui/tests/gallery/FakeBackend.qml" "$dir/qml/FakeBackend.qml"
    python3 - "$plugin/metadata.json" "$dir/metadata.json" "qml/$(basename "$view")" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1])); m["view"] = sys.argv[3]
json.dump(m, open(sys.argv[2], "w"), indent=2)
EOF
  else
    cp "$plugin/metadata.json" "$dir/metadata.json"
  fi
  cat >"$out/bin/muster-ui" <<EOF
#!/usr/bin/env bash
# dev runner (scripts/lib/ui-dev.sh): $base's compiled code, the QML of $root
export QML_XHR_ALLOW_FILE_WRITE=1
exec "$app" --module "$out/install" --modules-dir "$mods" "\$@"
EOF
  chmod +x "$out/bin/muster-ui"
}

# ui_dev_check <base runner dir> — fail when the runner's compiled half is not this
# tree's: its .rep differs (the view contract) or its shipped QML predates HEAD's in a
# way the backend would not match. The QML itself may differ — that is the point.
ui_dev_check() {
  local base="$1" app mods plugin root
  root="$(git rev-parse --show-toplevel)"
  read -r app mods plugin < <(ui_dev_resolve "$base") || return 1
  local rep
  rep=$(find "$mods" "$plugin" -name 'muster_ui.rep' 2>/dev/null | head -1)
  if [ -n "$rep" ] && ! cmp -s "$rep" "$root/ui/src/muster_ui.rep"; then
    echo "ui_dev_check: $base was built from another view contract (muster_ui.rep differs); make build" >&2
    return 1
  fi
  return 0
}

# ui_qt_env <base runner dir> — export what a bare `qml` / `qmllint` needs to see the QML
# as the runner does: the runner's own Qt 6 (qtdeclarative, qtbase plugins, qtsvg), read
# from the runner's closure, and Basecamp 0.4.0's Logos design system (ui_design_system). Sets QML_BIN, QMLLINT_BIN,
# LOGOS_QML_LIB (the directory holding Logos/Theme, Logos/Controls) and LOGOS_MESA_EGL
# (the closure's Mesa EGL vendor file, for GL on Xvfb; empty if the closure has none).
ui_qt_env() {
  local base_store app lib qd="" qb="" qs="" p
  LOGOS_MESA_EGL=""
  base_store=$(realpath "$1")
  read -r app _ _ < <(ui_dev_resolve "$1") || return 1
  lib=$(ui_design_system) || return 1
  for p in $(nix-store -qR "$base_store"); do
    case "$p" in
      *-qtdeclarative-6.*) qd="$p" ;;
      *-qtbase-6.*-only-plugins*) ;;
      *-qtbase-6.*) qb="$p" ;;
      *-qtsvg-6.*) qs="$p" ;;
      *-mesa-2[0-9].*) [ -f "$p/share/glvnd/egl_vendor.d/50_mesa.json" ] && LOGOS_MESA_EGL="$p/share/glvnd/egl_vendor.d/50_mesa.json" ;;
    esac
  done
  if [ -z "$qd" ] || [ -z "$qb" ] || [ ! -d "$lib/Logos" ]; then
    echo "ui_qt_env: cannot find Qt / Logos.Theme in $1's closure" >&2; return 1
  fi
  QML_BIN="$qd/bin/qml"; QMLLINT_BIN="$qd/bin/qmllint"; LOGOS_QML_LIB="$lib"
  export QML_IMPORT_PATH="$qd/lib/qt-6/qml:$lib"
  export QT_PLUGIN_PATH="$qb/lib/qt-6/plugins${qs:+:$qs/lib/qt-6/plugins}"
  export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1
  export QML_XHR_ALLOW_FILE_READ=1
}
