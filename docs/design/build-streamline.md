# Streamlining the Muster build

Status: changes 1, 2 and 3 built and green on bugger, 2026-12-10 (exo-6f0,
`spike/binary-deps-040`), branched from
`origin/main` at `aaad365f` (Muster 0.9.1, Basecamp 0.4.0). An earlier spike on November's
`main` (`spike/binary-deps`, Basecamp 0.3.2) is superseded; its one lasting lesson is the
measuring method below.

## How to read a memory figure

Nix's evaluator grows its heap into whatever memory it is allowed before it collects, so
peak RSS tracks the cap, not the work. The 7.4 GB of the 2026-10-05 freeze measured that
headroom. The only honest figure is **the smallest cap an evaluation completes under**, with
swap off:

```
systemd-run --user --scope -p MemoryMax=<cap> -p MemorySwapMax=0 nix eval --raw .#runner.drvPath --no-eval-cache
```

Every figure below is taken that way, with every source already fetched (a cold first fetch
may cost more). The cap covers the nix client only: derivation builds run under nix-daemon,
uncapped, which is how a build OOM-killed Claude Desktop on bean on 2026-12-09.

## What the build costs on `main` (Basecamp 0.4.0)

| | `main` `aaad365f` |
|---|---|
| `ui/flake.lock` | 10.7 MB, 14,923 nodes, nixpkgs at 8 revs |
| `module/flake.lock` | gitignored, so re-locked from nothing on a fresh clone |
| eval `module#lgx` | killed at a 2 GB cap |
| eval `ui#runner` (bugger) | **killed at 5 GB; completes at 6 GB in 89 s** of CPU |
| runner closure | 3.4 GiB (measured on the branch; the host is the same) |
| Muster's own share | `muster_module` 21 MB, `muster_ui` a few MB |

## Where it goes

1. **Dependencies come in as source flakes, though Muster needs only their binaries.**
   `module/` and `ui/` take delivery, lez_core, keystore, signer_manager, eth_rpc,
   tx_sender, monero backend, modules_state and storage as flake inputs, and `ui/` also the
   two lez-msig provers from this repo's own source. Each brings its own builder, SDK set
   and nixpkgs. The builders read three things from such an input: its contract
   (`packages.<sys>.lidl`, for the typed wrapper the builder generates for every
   dependency), its package (`packages.<sys>.lgx`, for the runner's module set), and what
   that package depends on (`config.dependencies`, `inputs`).
2. **Two builders.** `module/` builds on a fork of `logos-module-builder` with Basecamp
   0.4.0's SDK set; `ui/` on upstream `c1572d8f` with that builder's newer cpp-sdk,
   logos-module and plugin-qt. Two trees to lock, evaluate and bump.
3. **The runner's host is Basecamp's own dev build** (`app-standalone`, a source build of
   Basecamp at its 0.4.0 tag). Evaluating it alone is killed at 4 GB and completes at 6 GB
   (bean, 35 s). Its output is not in `cache.nix.logos.co`, so every fresh machine also
   compiles it. It is not the binary users run: that is the release AppImage.
4. **The edit-run loop is the release build.** A one-line Nim change re-evaluates
   everything (`--no-eval-cache` is forced, exo-fb7), recompiles `muster_module` from scratch
   and rebuilds the runner.

## Spike: changes 1 and 2 on Basecamp 0.4.0

### Change 1: dependencies as their released `.lgx` files (`349e2099`)

- `module/deps/deps.json` pins each dependency to the release Basecamp 0.4.0's catalogue
  serves, by URL and sha256 (from `infra/basecamp/bundle-0.4.0.tsv`): delivery 0.4.0 and the
  RLN modules it needs, lez_core 0.8.0, keystore, signer_manager, eth_rpc, tx_sender, fee,
  verified_proxy, storage 3.0.2, and the provers `lez_msig_module` 0.1.2 and
  `lez_msig_v04_module` 0.3.1 from the `muster-v0.9.1` release. Monero backend and
  modules_state are contract only: Muster names them optional, and the runner bundles neither.
- `module/deps/lidl/` holds the contracts, unmodified, as the source flakes built them.
- `module/deps/default.nix` turns each pin into a stub with exactly the three things a
  builder reads. The runner's host is a dev build, whose lgpm and liblogos accept only a
  `<platform>-dev` variant, so `lgx` is the release rebuilt by logos-package's own `lgx`
  tool into one dev variant holding the portable payload (hash tree recomputed);
  `lgx-portable` is the release cut to this system's variant.
- Every dependency source input is gone from both flakes; `ui/` reads the stubs from
  `muster_module`'s `binDeps` output. The UI's `deliveryForUi` / `storageForUi` contract
  patches went with them.

### Change 2: one builder (`559b69aa`)

`ui/flake.nix` follows `muster_module`'s builder. That fork is `c1572d8f` plus two commits
that touch only the Nim path, so the UI's C++ and QML build the same way; what changes is
the SDK set, which is now Basecamp 0.4.0's own (cpp-sdk `05e14426`, logos-module `a6ac9bd1`,
plugin-qt `98519c78`) instead of the builder's newer one. That is the right set for a UI
Basecamp 0.4.0 hosts (ADR-013), and the Basecamp check below confirms it loads.

### Measured

| | `main` | change 1 | change 2 |
|---|---|---|---|
| `ui/flake.lock` | 10.7 MB, 14,923 nodes, 8 nixpkgs revs | 932 KB, 1,428 nodes, 4 revs | 856 KB, 1,332 nodes, 4 revs |
| `module/flake.lock` | re-locked from nothing | 60 KB, 99 nodes, 2 revs | same |
| eval `module#lgx` (bean) | killed at 2 GB | 4.4 s at a 1.5 GB cap | same |
| eval `ui#lgx` (bean) | killed at 2 GB | | 5.6 s at a 1.5 GB cap |
| eval `ui#runner` (bugger), smallest cap | **6 GB, 89 s** | **5 GB, 56 s** | **5 GB, 58 s** |

### Checked on bugger (change 2, `make build`)

- **The runner builds**: 3.4 GiB, 385 store paths. Its module set is the thirteen dependency modules
  at the pinned versions (864 MB, each the release's own `linux-amd64` ELF) beside
  `muster_module` 0.9.1. The rest of the closure is the Basecamp dev host (LLVM 526 MB,
  qtwebengine 441 MB, mesa 239 MB).
- **`MUSTER_FLEET=local scripts/card-self-test.sh` passes**: readiness, decline and the
  information flow round-trip through the host, no QML errors.
- **Muster loads in the Basecamp 0.4.0 release** (`scripts/basecamp-profile.sh --fresh`,
  the release AppImage, every dependency from the release catalogue, Muster's portable
  `.lgx` from this branch; 20 packages): `muster_module` and `muster_ui_backend` load,
  `health()` is `ok`, `describe()` and `wallet_balances()` answer, the four optional
  modules not installed are skipped, and the Home page renders.

### What it shows

- Changes 1 and 2 do what they were meant to: lock files about 12× smaller, no dependency
  source fetched or evaluated, each package evaluating in about 5 s under 1.5 GB, one
  builder, and a runner that tests the very binaries Basecamp users install.
- **They do not bring the runner's evaluation under a small cap** (change 3 does). On 0.4.0 the floor is
  Basecamp's own dev host: evaluating it alone needs about 6 GB on bean, and the runner
  needs 5 GB with everything else removed. (On the November build the same runner fit under
  768 MB; Basecamp 0.4.0's dev host is what grew.) Nor do they shrink the runner on disk:
  the host is most of it.

## Change 3: the release AppImage as the runner's host (`497432a0`)

The runner launched a source build of Basecamp at its 0.4.0 tag. It now launches the
**release AppImage**, fetched by its `SHA256SUMS.txt` hash and extracted with nixpkgs'
`appimageTools.extractType2`, so nothing of Basecamp is evaluated or built, and the
self-tests run Muster in the binary users run. A release loads only portable packages, so
the runner installs `muster_ui`'s `install-portable` and every dependency's `lgx-portable`
(`collectModuleDeps { portable = true; }`) with the release's own portable lgpm (`88fd48e`).
The `logos-basecamp` input is gone. The release's `AppRun` passes its arguments to
`LogosBasecamp`, whose standalone mode (`--module`, `--modules-dir`) every build compiles in,
and it carries Qt's offscreen platform. The runner exists for x86_64-linux only, as the
AppImage does.

| | `main` | changes 1+2 | change 3 |
|---|---|---|---|
| `ui/flake.lock` | 10.7 MB, 14,923 nodes | 856 KB, 1,332 nodes | **72 KB, 119 nodes**, 2 nixpkgs revs |
| eval `ui#runner`, smallest cap | 6 GB, 89 s (bugger) | 5 GB, 58 s (bugger) | **2 GB, 7.7 s** (bean; killed at 1.5 GB) |
| runner closure | 3.4 GiB | 3.4 GiB, 385 paths | **1.7 GiB, 11 paths**: the release 881 MB, the dependencies 874 MB, `muster_ui` 20 MB |
| Basecamp built from source | yes, not in the Logos cache | yes | **no**: a 299 MB fetch, extracted in about a minute |

**The UI parity suite is green on it** (bugger, `MUSTER_FLEET=local scripts/ui-parity.sh`,
13 of 13): card, install, infra-safe, infra-threshold, audit, relaunch, leave and room-copy at
`df169735`; two-instance, invite, charter, split-btc and split at `de977288`, after one fix
to the harness (below), with foundry from `nix shell nixpkgs#foundry`.

**What the suite caught.** The four tests that start a second instance went red at first:
the local hub's address is read from delivery's "Started libp2p node" line, and the
`delivery_module` 0.4.0 the catalogue serves since its republication on 2026-12-01 bundles
logos-delivery v0.41, which logs "Libp2p node started" with the peer id cut short. `main`'s
source pin is v0.40. `ui_peer_config` (`scripts/lib/ui-build.sh`) now reads the address from
the "Starting switch for peer" line once the node has started, and still reads v0.40's. The
runner had been testing a delivery users do not get; it now tests the one they do.

**Also changed:** `scripts/lib/ui-dev.sh` reads the release's `AppRun` from the runner's
launch line as it read `bin/LogosBasecamp`.

**Landing it** (`7c29c1ab`):
- `scripts/check-run-targets.py` (pre-commit, CI) holds `ui/flake.nix`'s `basecampRelease`
  and its lgpm rev equal to `infra/basecamp/release-<version>.env`, which the flake (evaluated
  as `path:ui`) cannot read.
- The Nim UI's runner (`make build-nim`, exo-607) took the C++ runner's modules, now
  portable; its own liblogos is a dev build. `ui#runner-modules-dev` installs the same set
  from each stub's `-dev` repack (`module/deps/default.nix` `lgx`, kept for it) with the dev
  lgpm, and `scripts/build-runner-nim.sh` builds that.
- `scripts/catalog-release.sh` and `lgx-variants.yml` no longer override the provers' inputs.
- At `423b3a7d`, on bugger: `make build` and `MUSTER_FLEET=local scripts/ui-parity.sh`, 13/13
  green; `make build-nim` and the same suite with `MUSTER_UI=nim`, 13/13 green.
- `make build` on a machine whose user is not a trusted nix user (bugger) still compiles
  `muster_module`, `muster_ui` and lgpm locally: `cache.nix.logos.co` is ignored there. That
  is the machine's nix configuration, not this change.

## Later

- **One root flake**: with no `git+file:../` input, `make build`'s relock, absolute override
  and `--no-eval-cache` go, and the eval cache works again.
- **A dev loop with no nix in it**: nix builds the toolchain once; `make dev` compiles Nim
  with a persistent nimcache, links the plugin incrementally, and loads QML from the source
  tree, so a QML edit is a relaunch. The runner stays the reproducible check.
- **A slim AppImage**: Basecamp plus `muster_module` and `muster_ui`, its Package Manager
  installing the rest from Logos Official, as the catalogue install already does.

## Risks

- **A release tag's asset can change under it.** delivery 0.4.0 was republished upstream on
  2026-12-01 with new bytes, so `bundle-0.3.2.tsv`'s pin fails (exo-68a1). Pinning by hash
  makes that a loud failure, not a silent change.
- **Catalogue pins instead of source pins.** The runner now tests what the catalogue serves.
  That is what users install, but a dependency fix that is merged and unreleased is no longer
  reachable by bumping a flake input: it needs a release, or a local override.
- **The provers are taken from Muster's own release.** A change under `programs/lez-msig`
  needs a prover release and a new pin in `deps.json` before the runner sees it.
