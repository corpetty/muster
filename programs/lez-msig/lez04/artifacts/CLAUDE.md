# lez04/artifacts/

`msig.bin`: the ONE v0.4 guest (R0BF), built for LEZ v0.4.1 with `MSIG_BUILD_GUEST=1` and rzup's
1.91.1 toolchain from the current core and adapter, D19's rotation included (exo-3dc). Image id
`c0ee6351f3d53513a6ee5d31a1a4184e7ab6e06132df5b2bed752c06e11b888f`. Its image id is the program's
identity and every private PDA derives from it, so `methods/build.rs` embeds this file rather than
rebuilding the guest (nix never needs the risc0 guest toolchain). Deployed immutable on the LEZ testnet
(v0.4.1) on 2026-12-07 at `7K9JNgKtJgGng5Ru9LnmiuTk7FmQUYYJVBXsdBtDA96o`; replace it only with a
build you deploy.

Until 2026-12-04 this directory held two rc3 guests: `msig.bin`, the program on the LEZ 0.4.0-rc3
devnet at `2tTh5nUpBxtTAoQBCQbzmG32JGapm2KaEpH9oxktGanG` (reset since), which predated rotation, and
`msig-next.bin` (image `c2ca1f99…80c9`), undeployed. v0.4.1 needed both rebuilt, so there is one
(docs/design/lez-msig.md D20).
