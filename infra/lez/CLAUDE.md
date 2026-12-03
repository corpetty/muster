# infra/lez/

`localnet.sh` builds and starts a local LEZ standalone sequencer at `127.0.0.1:3040`. By
default it runs v0.3.0, the line the public testnet runs since 2026-09-30 (exo-eb6.4);
`MUSTER_LEZ_VERSION=v0.2.4` runs the old one. Each start is a fresh chain, with 15s blocks
and RISC0_DEV_MODE. `localnet.sh stop` stops it. The clone and build live outside the
repo, in `$MUSTER_LEZ_DIR` (default `~/.cache/muster/lez-<version>`).

On v0.3.0 there is no faucet. The script keeps a **funder**: a wallet of LEZ's own CLI
(`wallet`, in `$MUSTER_LEZ_DIR/.muster-funder`) whose public account is the one genesis
supply account the script writes. `localnet.sh fund <account> <amount>` sends from it, as a
person holding native LEZ would. `scripts/lez-local-self-test.sh` is the check: a runner's
real lez_core wallet on this zone (`MUSTER_LEZ_WALLET_RPC`), funded by the funder, reads its
balance back. Since exo-7a3.11 the wallet is lez_core 0.8.0 (LEZ v0.4.1), so that check runs on
`MUSTER_LEZ_VERSION=v0.4.1` by default.

`funder.sh` is the zone's funder for ANY zone (exo-eb6.4.5): one wallet of LEZ's CLI per zone
— the local zone's is the genesis funder above, the testnet's lives in
`~/.cache/muster/lez-funder-testnet` — whose single public account is what someone holding
native LEZ funds once; `funder.sh --zone testnet account` prints it. `account | balance |
fund <id> <amount> | deploy <prog.bin>`; `localnet.sh fund` and `deploy` delegate to it. The
v0.3 e2e tests and `scripts/split-lez-testnet.sh` fund their accounts through it on the zone
their URL names (`tests/probes/lez_funding.nim`, `MUSTER_LEZ_E2E_FUND` per account). The
funder's key is in its wallet home on THIS machine: another machine needs that directory
copied, or its own funder funded.

`localnet.sh deploy <prog.bin>` deploys a v0.3 program (risc0's R0BF `.bin`) through LEZ's
`program_loader`, the funder paying, and prints the program's account id: its header
account, from which every PDA it owns is derived. The v0.3 multisig program (exo-eb6.4.4,
`docs/design/lez-multisig-v03.md`) is deployed this way, and its own e2e (`e2e_v03` in the
port's workspace) runs against this zone with `localnet.sh fund` as its funding command,
and muster's room drives it there (`module/tests/lez_multisig_live_v030_e2e.nim`).

On v0.3 a transaction whose program refuses it is still included, pays its fee and burns
its signers' nonces; the RPC reports no outcome. Judge a step by the state it changes,
never by inclusion (`docs/labbook/lez-v03-migration.md` trap 8).

`MUSTER_LEZ_VERSION=v0.4.0-rc3` runs the 0.4 line (transactional actors; lez-msig's port,
roadmap M3, `programs/lez-msig/lez04`). Its sequencer is `setup` into a home from LEZ's
`networks/local.json`, then `start`ed; the funder is LEZ's published local test key, which that
genesis funds, imported into a CLI wallet whose password comes from `LEE_WALLET_PASSWORD`.
Two v0.4 differences the scripts carry: a public account no one has used yet is admitted only
by its key (`funder.sh fund <id> <amount> <public key hex>`), and deploys are `--immutable`.

The v0.2.4 line is the chain for `module/tests/lez_multisig_live_e2e.nim` (exo-3c9) and the
v0.2.4 LEZ FROST e2e tests (`lez_frost_account_e2e`, `lez_frost_room_e2e`). Their v0.3
successors run on the v0.3 zone: `lez_frost_v030_e2e` and `lez_frost_room_v030_e2e`
(exo-eb6.4.3, closed) and `lez_multisig_live_v030_e2e` (exo-eb6.4.4). The v0.2.4 multisig test deploys
the program when `MUSTER_LEZ_MULTISIG_BIN` names the guest binary, built from
logos-co/lez-multisig PR #45 or later, ImageID 2ced3d30…d4c7.

Rules:
- The sequencer is untrusted, user-configured infrastructure (invariant 8). Muster reaches
  it only through JSON-RPC (`wallet/lez_multisig_live.nim`) and through lez_core.
- Keys stay in the TEST's keystores and wallets: member keys are keystore-derived, a
  muster wallet's keys stay in its lez_core, and the funder's stay in the CLI's home.
  muster never holds the funder's key.
- Keep the chain fresh per run. The e2e uses random create keys and labels, so a reused
  chain also works, but a fresh one is the reproducible case.
- The build traps (libclang for RocksDB, r0vm for genesis, a C++ compiler and its rpath)
  are in the script header and `docs/labbook/lez-multisig-versions.md`.
- The nix libraries on the binaries' rpath (gcc's libstdc++, pcsclite) live in the nix
  store, outside `$DIR`. A build restored from a cache or kept across a nix GC can lose
  them, so `build()` (run by every start) re-links any binary whose libraries do not load
  (exo-98e, `docs/labbook/lez-v03-migration.md` §13).
