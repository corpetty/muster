# lez04/methods/

Embeds the v0.4 guest (`../artifacts/msig.bin`, the only one since LEZ v0.4.1, D20) and its image id; `MSIG_BUILD_GUEST=1` builds it with risc0-build (rzup's toolchain) instead. `guest/` is the actor handler over msig_core (`guest/src/bin/msig.rs`); it is excluded from the workspace and has its own lockfile, seeded from LEZ v0.4.1's.
