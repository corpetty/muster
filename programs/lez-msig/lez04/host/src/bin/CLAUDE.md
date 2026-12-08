# lez04/host/src/bin/

`msig_vectors04.rs`: ground truth for muster's Nim port of LEZ v0.4.1 public transactions (`module/src/lez/tx.nim` `LezMessage4`, `module/src/lez/keys04.nim`), from LEZ's own crates: a public account's key schedule, both messages, the value each signer signs in a zone, LEZ's witness entries; its output is `module/tests/vectors/lez-msig/v04.json`.

`msig_rotation_vectors04.rs`: ground truth for Muster's port of D19's bytes (a `Rotate` proposal, its
id and approval, the Execute and Sweep envelopes, the retired record, the handover), from fixed inputs
(`module/tests/vectors/lez-msig/v04-rotation.json`).

`msig_bench04.rs`: RFP P.1/P.2 on v0.4, REAL proving only (refuses `RISC0_DEV_MODE`): for each M, a
fee-account top-up, a private Create, a deposit and an M-signature payment, every fee in the proof;
`rotate` adds D19's fee sweep, rotation, late deposit and sweep.
`cargo run --release -p msig_host04 --bin msig_bench04 -- 1 3 5 10`. A binary because LEE refuses its
test-utils in a release build, and the tests' dev-dependencies enable them.

`msig_exec04.rs`: `exec::exec_request` as a CLI, one JSON request on stdin, one answer on stdout;
Muster's `CliMsigProver` runs it against a v0.4 zone.

`msig_recipient_vectors04.rs`: ground truth for Muster's Nim reading of a private payee: a
`lee_core::Recipient` as borsh and the address it derives, plain and blinded
(`module/tests/vectors/lez-msig/v04-recipients.json`).
