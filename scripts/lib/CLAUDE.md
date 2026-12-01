# scripts/lib — shell helpers the self-tests source

`ui-build.sh` picks which UI build an offscreen self-test drives (`MUSTER_UI=cpp|nim`) and launches and cleans up its instances. The C++ backend is the default. The Nim (seaqt) port is epic exo-607, `docs/design/seaqt-ui.md`.

- **Source these files, never execute them.** A self-test does `. scripts/lib/ui-build.sh`, then `ui_require_runner`, then `trap ui_cleanup EXIT`.
- **The contract** in `ui-build.sh`'s header is what makes the self-tests a parity oracle for the Nim build. Change it only together with every script that relies on it.
- **Cleanup is per session.** `ui_launch` starts each instance under `setsid`, and `ui_cleanup` kills only those sessions. Never go back to a machine-wide `pkill -f logos_host_qt`: other sessions and other self-tests run on the same machine.
- `scripts/ui-parity.sh` runs the whole suite for one build and prints a green/red table.
- `portable.sh` is sourced by the release tooling that runs on Linux and macOS (`scripts/catalog-release.sh`): `lgx_variant` (this host's `.lgx` variant) and `sha256_of`. Its header lists the bash 3.2 and Darwin-tool spellings to avoid.
- **The C++ build runs in Basecamp 0.4.0's standalone mode** (exo-c67): the backend is the core module `muster_ui_backend`, and its `[muster_ui]` lines reach a self-test's log beside every other module's. Before 0.4 it ran in ui-host, whose lines went to the systemd journal unless `QT_FORCE_STDERR_LOGGING=1` (exo-ca3).
