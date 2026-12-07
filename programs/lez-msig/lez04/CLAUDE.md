# programs/lez-msig/lez04/

lez-msig on LEZ v0.4 (transactional actors), roadmap M3, exo-0d3.9. Its own cargo workspace:
LEZ v0.3 and v0.4 cannot share one dependency graph. The rules are the same `../core`
(`msig_core`), unchanged; only the adapter moves.

- `v04/`: `msig_v04`, the wire types and the account derivation (a private PDA has no identifier).
- `methods/`: embeds the guest (`artifacts/msig.bin`) and its image id.
- `host/`: `msig_host04`, transactions for both postures, the executor (`exec.rs`) and the tests on
  LEE's own state (`V03State`, the type kept its name at v0.4.1).
- `module/`: `lez_msig_v04_module` 0.3.0 (lez_msig_module for LEZ v0.4, named apart so a host holds both), the executor as a Logos module (exo-cc7). This directory is its
  module package: `metadata.json`, `lez_msig_v04_module.lidl` (v0.3's contract plus `topup` and the fee
  account's notes), `generated/` (`tools/regen.sh`), `flake.nix` (`nix build .#lgx-portable`), which
  stages `../core` inside its source since the builder compiles only this directory.
- `idl/lez_msig.json`: the IDL, `spel generate-idl` over `../core` with the types named in `spel.toml`
  (msig_core stays free of SPEL); `tools/idl.sh` regenerates it, `--check` is CI's (exo-7610, README "IDL").
- `artifacts/msig.bin`: the ONE v0.4 guest (D20 since LEZ v0.4.1): the current core and adapter, D19's
  in-program rotation included (exo-3dc), image id
  `c0ee6351f3d53513a6ee5d31a1a4184e7ab6e06132df5b2bed752c06e11b888f`, embedded by `methods/build.rs`;
  `MSIG_BUILD_GUEST=1` rebuilds it. Deployed immutable on the LEZ testnet
  (v0.4.1) on 2026-12-07 at `7K9JNgKtJgGng5Ru9LnmiuTk7FmQUYYJVBXsdBtDA96o` (labbook §30). The rc3 line's two guests
  (the devnet's deployed program, which predated rotation, and `msig-next.bin`) are gone: both had to
  be rebuilt, and the devnet that ran the first was reset. The executor (`host/src/exec.rs`, so
  `msig_exec04` and the module) proves only for this image; a program whose loader header on the zone
  names another is `wrong-program`, and `derive` answers `rotates: false` for it.

Pins: LEZ `v0.4.1`. Both `Cargo.lock` files are seeded from LEZ v0.4.1's own lockfile, so risc0
resolves to what LEZ locks (risc0-zkvm 3.1.0, risc0-build 3.0.7, risc0-binfmt 3.0.6); a fresh resolve
can pick versions LEZ does not build with (labbook `docs/labbook/lez-v04-port.md`, traps 1 and 21).
Build: `cargo test -p msig_host04` (the guest comes from `artifacts/`; `MSIG_BUILD_GUEST=1` rebuilds it with
rzup's toolchain). The private posture runs on LEE's state and on a local v0.4.1 zone; on the 0.4.0-rc3
devnet it ran with real proofs (exo-05f): fee-account top-up, Create, deposit, payment, every fee in the proof from the group's
fee account (D17), proved undisclosed (D18). Muster drives it through `msig_exec04`
(`lez_msig_private_e2e`), and through the real UI on the devnet (`scripts/lez-msig-private-self-test.sh`). A
private payee (sealed, claimed by it alone) and a private Call run on LEE's state. A private payee from the
room shipped in Muster 0.4.0 (exo-ea3, closed); a private Call from the room runs on a local 0.4 zone
(exo-0db, `lez_msig_private_e2e` §12).
