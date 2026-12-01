# programs/lez-msig/lez04/

lez-msig on LEZ v0.4 (transactional actors), roadmap M3, exo-0d3.9. Its own cargo workspace:
LEZ v0.3 and v0.4 cannot share one dependency graph. The rules are the same `../core`
(`msig_core`), unchanged; only the adapter moves.

- `v04/`: `msig_v04`, the wire types and the account derivation (a private PDA has no identifier).
- `methods/`: embeds the deployed guest (`artifacts/msig.bin`) and its image id.
- `host/`: `msig_host04`, transactions for both postures, the executor (`exec.rs`) and the tests on
  LEE's own state (`V03State`, the type kept its name at v0.4.0-rc3).
- `module/`: `lez_msig_v04_module` 0.2.1 (lez_msig_module for LEZ v0.4, named apart so a host holds both), the executor as a Logos module (exo-cc7). This directory is its
  module package: `metadata.json`, `lez_msig_v04_module.lidl` (v0.3's contract plus `topup` and the fee
  account's notes), `generated/` (`tools/regen.sh`), `flake.nix` (`nix build .#lgx-portable`), which
  stages `../core` inside its source since the builder compiles only this directory.
- `idl/lez_msig.json`: the IDL, `spel generate-idl` over `../core` with the types named in `spel.toml`
  (msig_core stays free of SPEL); `tools/idl.sh` regenerates it, `--check` is CI's (exo-7610, README "IDL").
- `artifacts/msig.bin`: the deployed v0.4 guest (the devnet's program, image id checked), embedded by
  `methods/build.rs`; `MSIG_BUILD_GUEST=1` rebuilds it.
- `artifacts/msig-next.bin`: the next guest, NOT deployed: the current core and adapter, with D19's
  in-program rotation (exo-3dc). A new image, so a new program id. Tests of rotation run it
  (`next_program()`, `Msig::with_guest`); the devnet keeps the deployed one until it is redeployed.
  The executor (`host/src/exec.rs`, so `msig_exec04` and the module) embeds BOTH guests and proves each
  request with the one whose image the program's loader header on the zone names (`wrong-program`
  otherwise), so one prover serves multisigs on either program; only the next one takes `feeSweep`,
  `rotate` and `sweep` (`rotation-unsupported` otherwise; docs/design/lez-msig.md D20).

Pins: LEZ `v0.4.0-rc3`. Both `Cargo.lock` files are seeded from LEZ rc3's own lockfile, because
risc0-zkvm 3.0.5 is yanked and a fresh resolve picks 3.1.0, which does not build with LEZ.
Build: `cargo test -p msig_host04` (the guest comes from `artifacts/`; `MSIG_BUILD_GUEST=1` rebuilds it with
rzup's toolchain). The private posture runs on LEE's state, on a local zone and on the devnet with real
proofs (exo-05f): fee-account top-up, Create, deposit, payment, every fee in the proof from the group's
fee account (D17), proved undisclosed (D18). Muster drives it through `msig_exec04`
(`lez_msig_private_e2e`), and through the real UI on the devnet (`scripts/lez-msig-private-self-test.sh`). A
private payee (sealed, claimed by it alone) and a private Call run on LEE's state. A private payee from the
room shipped in Muster 0.4.0 (exo-ea3, closed); a private Call from the room runs on a local 0.4 zone
(exo-0db, `lez_msig_private_e2e` §12).
