# lez-msig on LEZ v0.4 (v0.4.0-rc3, then v0.4.1): traps found the expensive way (exo-0d3.9)

*2026-11-20. Roadmap M1 (the devnet runs v0.4.0-rc3). Code: `programs/lez-msig/lez04`,
`module/src/lez/tx.nim` (`LezMessage4`), `module/src/wallet/lez_msig_chain.nim`,
`infra/lez/{localnet,funder}.sh`.*

1. **risc0-zkvm 3.0.5 is yanked.** A fresh resolve picks 3.1.0, which does not build with LEZ
   (`risc0-zkos-v1compat`). Seed both the host's and the guest's `Cargo.lock` from LEZ rc3's own
   lockfile.
2. **The sequencer is set up, then started.** `sequencer_service setup <home> --config
   networks/local.json --funding-public-key <key> --create-channel`, then `start <home>`. A
   second instance on the same port fails to bind, but the RPC check still passes against the
   first one: stop stray sequencers before starting.
3. **The wallet encrypts its storage.** It reads the password from `LEE_WALLET_PASSWORD`; without
   it, it prompts on a terminal (`os error 6` with none).
4. **A public account no one has used must be admitted.** A transaction that declares it fails
   ("declared public but not admitted") unless it carries evidence: the account's **key**, or
   for a PDA its (program, seed). Consequences:
   - funding a fresh account takes its public key (`wallet auth-transfer send --to-pk`,
     `funder.sh fund <id> <amount> <key>`);
   - a lez-msig Create on a public PDA carries `Pda { program, seed }` evidence;
   - a payee no one has used is **left undeclared**, and its credit waits as a pending message
     it claims. The wallet does the same. Declaring it would refuse the whole transaction.
5. **A payment's credit is an async message.** It lands in the same transaction only when the
   payee is a declared public actor. A test that reads the payee's balance needs a payee that
   exists.
6. **The account view renamed shards to actor states.** `getAccount` answers
   `{nonce, data: {actor_states: {<program>: [bytes]}}}`, or `null` for an account no one has
   used. The native balance is still the native program's 16 little-endian bytes.
7. **The message changed shape; the hash and wire form did not.** On 0.4 the message carries:
   - a public context: the actors (a set), the authorized accounts (the nonces' accounts) and
     the promotions;
   - the root call, then an optional fee;
   - a nonce map;
   - the admission evidence.

   The hash is still SHA-256 under `/LEE/v0.3/Message/Public/`, and `sendTransaction` still
   carries base64 of `0x00 ‖ borsh(tx)`. Held to vectors from LEZ's crates
   (`tests/vectors/lez-msig/v04.json`).
8. **The lez-msig envelope is unchanged for the public posture.** `create_key ‖ 0 (Public) ‖ op`
   is the same bytes as on v0.3, so the room's proposals and approvals carry over. A private
   PDA's placement loses its identifier, so private addresses change (D13).
9. **A refused transaction burns its whole declared gas.** Measured on a local 0.4.0-rc3 zone at
   base fee 8 (exec and storage), the public posture:

   | step | what the payer paid |
   |---|---|
   | Create (2-of-3) | 834,360 (fits a 110k gas limit) |
   | Execute, 2 approvals, a payment | 4,657,224 (about 580k gas) |
   | Execute refused below threshold, gas limit 4M | 32,006,640: the whole limit × 8, plus storage |

   The sequencer refuses a `max_fee` below the fee reserve, which is about the gas limit × the
   base fee ("max_fee 400000 below the fee reserve 8005280" for a 1M limit). A refusal then costs
   the whole reserve. So Muster has to declare a gas limit close to what a step uses: under v0.3's
   wallet default (2M gas), every refusal costs about 16M. The sequencer has no simulate call
   (LEZ's wallet simulates by running the program itself), so Muster declares a per-step limit
   from a model fitted to what each step meters on LEE's own state (exo-50c,
   `module/src/lez/msig_gas.nim`, vectors from `lez04/host/tests/v04_gas.rs`):
   - each approval or executor signature is a BIP-340 verification in the guest, about 275k
     cycles: a 2-of-3 Execute meters about 580k, a 10-of-10 about 2.78M;
   - a config change costs about 29k more per member; Create about 30k per member;
   - ExecuteQueued carries no signatures, about 30k;
   - the fee cap is the reserve at twice the next block's base-fee ceiling (`getFeeState`).

   Whether the payer must also hold the whole reserve was not tested.
10. **The devnet makes a block about a minute apart**, irregularly (0.4.0-rc3 devnet,
    2026-11-20). A local zone makes one every 15 s. Waits sized for a local zone time out there.
11. **On the devnet** (2026-11-20), the program deployed immutable at
    `2tTh5nUpBxtTAoQBCQbzmG32JGapm2KaEpH9oxktGanG` (hex `1c0a7ce6…8170d`); the deploy cost about
    8.6M. `live_public04` passed there with a 700k gas limit:
    - Create 834,360;
    - an Execute refused below threshold 5,606,640: the whole limit, again;
    - a 2-of-3 Execute that paid 4,687,312.
12. **Muster's room drives it on the devnet** (2026-11-20, exo-50c): `lez_msig_live_e2e` passed 7/7
    against the deployed program, every step under its own gas limit (`lez/msig_gas.nim`): the
    ceremony, Create, a 2-of-3 payment, R.2's stale epoch, a queued time-locked payment, nothing sent
    below threshold, a multisig over a member's disclosed account. Run with
    `MUSTER_LEZ_VERSION=v0.4.0-rc3 MUSTER_LEZ_E2E_FUND=50000000 MUSTER_LEZ_E2E_WAIT_SCALE=4
    TEST_TIMEOUT=5400 MUSTER_LEZ_MSIG_PROGRAM=1c0a7ce6…8170d TEST_ARGS=http://46.225.45.199:3040
    module/tests/run-suite.sh e2e lez_msig_live`; about 25 minutes at a block a minute, so the
    suite's default 900 s budget cuts it off in step 7. `funder.sh` must run the 0.4 wallet
    (`MUSTER_LEZ_VERSION`): the v0.3.0 one fails a deploy on a v0.4 zone at its first segment,
    reading a fresh account's `null`.
13. **The private posture on the devnet** (2026-11-21, exo-05f): `live_private04` passed with real
    proofs against the immutable program, every proof naming no program (D18):
    - a top-up of the group's fee account (104 s to prove, 229 KB);
    - Create at the private PDA (257 s);
    - a deposit (233 s);
    - 1 of 2 refused while proving, nothing sent;
    - a 2-of-3 payment to a public payee (292 s).

    Each fee was 5,704,443 in the proof; the funder spent about 34.2M on the run. Run with
    `CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS=true cargo test --release -p msig_host04 --test
    live_private04 -- --nocapture` and `MSIG_LIVE_WAIT_S=900`. A test enables LEE's test-utils
    through its dev-dependencies, and LEE refuses them in a release build unless debug assertions
    are on. Those assertions make proving about 38% slower than `msig_bench04`'s figures.
14. **Muster's room drives the private posture on 0.4** (2026-11-21, exo-05f): `lez_msig_private_e2e`
    passed 9/9 on a local 0.4.0-rc3 zone through `msig_exec04` (lez04's executor, the same JSON as
    v0.3's plus `feeNote` / `feePost` / `topup`). The group's fee account has its own notes in the
    room (`lmsig/<ck>/feenote/<n>/<who>`), numbered apart from the vault's: a top-up changes only
    the fee note, every other step both. A member who lost both recovers both from the chain.
    Run with `MUSTER_LEZ_VERSION=v0.4.0-rc3 RISC0_DEV_MODE=1 MUSTER_LEZ_MSIG_PROGRAM=<hex>
    module/tests/run-suite.sh e2e lez_msig_private`, after `cargo build --release -p msig_host04
    --bin msig_exec04` in `programs/lez-msig/lez04`. Hosted in Basecamp it still needs the
    `lez_msig_module` rebuilt from lez04.
15. **The 0.4 prover as a Logos module** (2026-11-21, exo-cc7): `lez_msig_module` 0.2.0 builds from
    `programs/lez-msig/lez04` (`nix build "git+file://…?dir=programs/lez-msig/lez04#lgx-portable"`, an
    86 MB `.lgx`) and loads in `logoscore` 0.3.1: `health` answers `line: v0.4` with the devnet
    program's image id, `derive` the private PDA and the fee account. Two traps on the way:
    - the module builder copies only the package directory into its sandbox, so `msig_core` in
      `../core` is staged inside by the flake (import-from-derivation, which `nix flake show`
      refuses and `nix build` allows);
    - a path dependency inside the workspace directory becomes a workspace member, so the staged
      core pulled its dev-dependencies (`proptest`) into a lockfile without them, and the offline
      build failed with "no matching package named `bit-set`". The staged workspace excludes it.
16. **The private posture through the real UI on 0.4** (2026-11-21, exo-cc7):
    `scripts/lez-msig-private-self-test.sh` passed on a local 0.4.0-rc3 zone, in a runner built with
    `make build LEZ_MSIG_DIR=programs/lez-msig/lez04` (`lez_msig_module` 0.2.0 in its module set).
    Two runners in one room: a private 2-of-2 opened, the fee account topped up through the
    ceremony's create key, created through the hosted prover, a deposit, a payment approved on the
    card and settled. The payee was paid exactly, both runners were final, 71 s in all with dev-mode
    proofs. The first attempt found a real bug: the top-up went out before the opener's account was
    funded, the job's proof failed minutes later, and nothing said so. A deposit or top-up now checks
    the payer's balance first, and a failed job is logged.
17. **The same, on the devnet with real proofs** (2026-11-21, exo-cc7): `MUSTER_FLEET=local
    LEZ_RPC=http://46.225.45.199:3040 MSIG_PROGRAM=1c0a7ce6…8170d MSIG_REAL_PROOFS=1 MSIG_WAIT_S=3000
    MSIG_MEMBER_FUND=60000000 scripts/lez-msig-private-self-test.sh`: two runners, the hosted
    `lez_msig_module` 0.2.0 proving for real, every proof undisclosed. The top-up, Create, deposit and
    settled 2-of-2 payment were all final in 925 s, and the payee was paid exactly.
18. **Deposits from outside the group, from the room** (2026-11-22, exo-05f): a private Create
    registers the vault's recovery binding, so anyone can pay the vault's address from a public
    account; the zone publishes the credit in the clear. Every private transaction then collects
    deposits from a cursor into the publication stream (at most 4 per transaction, a private
    transaction holding at most 8 private actions), and the room carries the cursor beside each
    sealed note. A member who recovers the note from the chain recovers the cursor too: a claim's
    nullifier (`Nullifier::for_message(nsk, commitment, position)`) appears among the transaction's
    private actions, so the first deposit no block collected is the cursor.
    `lez_msig_private_e2e` step 11 on a local zone: an outsider's public payment, collected by the
    next settled transaction. LEZ's wallet CLI cannot make that payment (it declares `--to` public);
    Muster builds it (`lez/tx.nim` `nativeTransfer04`).
19. **The two lines' provers side by side** (2026-11-23, exo-cc7): one module name, `lez_msig_module`,
    for two builds (0.1.0 for v0.3, 0.2.0 for v0.4) meant a host held one or the other, and the
    builder resolves a dependency by name, so the catalogue could not carry both. The v0.4 executor is
    now `lez_msig_v04_module` (0.2.0). `muster_module` declares both optional (`~0.1.0`, `~0.2.0`),
    reads the zone's line once per RPC, and calls that line's module (`proverModuleFor`); the card's
    "What this needs" names it. `make build` now puts both in the runner (`LEZ_MSIG_DIR` is gone).
20. **risc0's recursion circuit answers 403** (2026-11-23, exo-ba5): `risc0-circuit-recursion`
    4.0.4's `build.rs` downloads `zkr/744b999f…8849.zip` from risc0's S3 bucket, which now answers
    403 Forbidden. A cargo build in a fresh `target/` fails ("failed to run custom build command for
    `risc0-circuit-recursion`"); a nix build fails on any machine whose store lacks the zip. Cargo:
    `RECURSION_SRC_PATH=<a copy of the zip>`. Nix: both prover flakes list a second URL, the copy
    attached to the `muster-v0.4.0` release, pinned by the same hash; S3 stays first so the store
    path is unchanged.

## LEZ v0.4.1 (2026-12-04)

*The v0.4 line moved from v0.4.0-rc3 to v0.4.1, the LEZ lez_core 0.8.0 and `localnet.sh` run. msig_core
did not change. Code: `programs/lez-msig/lez04`, `module/src/lez/{tx,keys04,msig_gas}.nim`,
`module/src/wallet/lez_msig_{chain,private}.nim`. Run on a local v0.4.1 zone with dev-mode receipts.*

21. **Seed both lockfiles from LEZ v0.4.1's, again.** LEZ v0.4.1 locks risc0-zkvm 3.1.0,
    risc0-build 3.0.7 and risc0-binfmt 3.0.6; the workspace pins follow (`=3.0.7`, `=3.0.6`, the
    guest's `=3.1.0`). Copying LEZ's `Cargo.lock` over both and letting cargo prune and add our own
    crates kept every shared version at LEZ's. risc0-circuit-recursion 4.1.0 ships its zkr files as
    crates, so trap 20's S3 download and `RECURSION_SRC_PATH` are gone for this line (the v0.3 line
    still needs them). The zone wants r0vm 3.1.0 (`~/.cache/muster/risc0-3.1.0`, which `localnet.sh`
    picks from the checkout's lock).
22. **A public account's key rotates with every transaction.** v0.4.1 derives a Schnorr key per
    nonce from a `PublicAccountSecret`; the account id is the hash of its nonce-0 key state (33 bytes:
    type, commitment), and the account stores its current key under the signature program
    (`getAccount` shows it as one more actor state). A witness is `{auth_data, next}`: the signature
    and the key it signs with (the initial key state first at nonce 0), and the key state it rotates
    to. What a signer signs is the message hash bound to the zone (`getZoneId`, new) and to every
    signer's next key. Consequences:
    - Muster's member key is now the account's root secret (`Keystore.lezMemberKeyState04`,
      `lezMemberAuth04`, `lez/keys04.nim`); the payer's account is no longer its key's hash;
    - the prover cannot hand back a bare hash to sign: `fund`/`topup` take `payer` and `payerNext`
      (the key state at nonce + 1) and `send` takes `{authData, next}`;
    - funding a fresh account names its initial key state (`funder.sh fund <id> <amt> <33-byte hex>`);
    - a v0.4 zone that answers no `getZoneId` is rc3, and Muster refuses to send there by name.
23. **Each declared actor names its authority.** `PublicExecutionContext.actors` is a map to
    `Authority` (`None` or `Signer`), and the context gained `private_signers`. A depositor's native
    balance must be `Signer` or the transfer is unauthorized; the multisig and what its outflow
    touches are `None`. The fee declaration moved out of the execution to after the nonces, and Key
    admission evidence is a key state. Grants became explicit (`SyncMessage.grants`,
    `ReceiveInput.grants`, `is_authorized()` a method): a seed grant reaches only its target (D16
    narrower). An authorized private witness names the programs it grants (`signer_programs`).
24. **A private fee is priced by size.** `private_fee_required(cycles, data_bytes, exec, stor)`,
    the proof charged at `PROOF_BYTES` (223,047) whatever its real size. The executor measures each
    transaction unproven first, as LEZ's wallet does (`Msig::with_fee_pricing`). Measured on a local
    zone at ceilings 9/9: every private step about 5.75M (Create 5,749,713; deposit 5,754,474; a 2-of-3
    payment 5,751,801), so the charged bytes are 3–7 KB beyond the proof. Muster bounds a fee
    account's next fee at `PROOF_BYTES` + 16 KiB (5,842,755 at 9/9). Public steps, at base fee 8:
    Create 843,584; a refusal below threshold the whole 4M limit, 32,006,992; a 2-of-3 payment 4,645,848
    (rc3: 834,360, 32,006,640, 4,657,224). Every step's cycles moved by about 1% (v04-gas.json).
25. **The first top-up was refused**: "private transaction has a public part that can fail but no fee
    fallback: fund the payer beforehand or declare a public payer". A private transaction whose public
    part can fail (a public debit, a public payee's credit, a Call) must carry a fee fallback the zone
    settles alone if that part fails, and the fallback exists only when the in-proof payer's note
    covers the fee by itself. A fee account with no note cannot. So a top-up's depositor declares and
    pays its fee publicly (`Fee::Declared`; 5,901,714 declared at 9/9), and the fee account receives
    all of it. Every later private step pays from a fee note that covers it, so it has its fallback.
26. **Smaller API moves.** A clear publication is bare (`Publication::Clear(body)`) and the page
    carries each address's recovery binding (`PublicationsPage.recovery_bindings`); a note is
    decrypted keyed by the commitment it opens, which may sit in another action; the publication
    chooser is called once with every body, also with none, and must answer `Ok([])` then (a test
    closure that always refused failed every claim); the loader header decodes through
    `program_loader_core::LoaderActorState`; `with_named_programs` became `with_programs_at`, and
    a state seeded outside test-utils (the release-mode bench) goes through `GenesisBuilder`.
27. **One guest.** Both rc3 guests had to be rebuilt; the devnet that ran the deployed one was reset,
    so nothing older needed proving. `artifacts/msig.bin` is the current core with rotation, image
    `c0ee6351…888f` (rzup 1.91.1), and the prover proves for it alone (D20 revised).
    `lez_msig_private_e2e` §1–§14 passed on it in 593 s, §13–§14 rotating on the same program.
28. **Open: a member's own LEZ account as an approval key.** `coordination/member_accounts.nim`
    (exo-1f9) derives a disclosed account's address from its x-only key, the v0.3/rc3 rule. On
    v0.4.1 the address comes from the account's nonce-0 key state, and the account's key changes with
    every transaction, so a stable x-only approval key no longer names a v0.4.1 account. The flow
    still works, since the program checks the approval key, never the address: `lez_msig_live_e2e`
    (the public posture from a room) passed 8/8 on the local v0.4.1 zone, its step 7 included. But
    the address the room shows for such an account is the rc3 form, which names no account on
    v0.4.1. Not changed by this port.
29. **Review of the port (2026-12-04).** Five things the first cut got wrong:
    - a failed getZoneId (a timeout, a reset) read as "no getZoneId, so rc3" and was cached until
      restart. Only a JSON-RPC method-not-found (-32601) now reads as rc3 (`isMethodNotFound`,
      checked against a fake sequencer through the real client); anything else raises, and a line is
      kept only from a read that succeeded;
    - the rc3 line fell through to v0.3 paths in the prover choice and the private seam. It is now
      refused by one name (`unsupported-zone`, `refuseRc3`) on every path, and every v0.4 branch
      compares to `LineV04`;
    - `lez_member_account` still named the x-only key's account, not the one `payer()` pays from on
      v0.4.1. Both now go through `memberAccountOn`, and the admitting key is the 33-byte nonce-0 key
      state the funder takes;
    - the fee pre-checks assumed no effect cycles. The executor now refuses a transaction metering
      past 200,000 effect cycles or `PROOF_BYTES` + 16 KiB (`fee-over-bound`), and the bounds a client
      checks take both at that cap: 7,642,755 for an in-proof fee and 8,047,755 for a top-up's at 9/9
      (measured: about 5.75M and 5,901,714; every step here meters 0 effect cycles, since its public
      part is the native program's);
    - an installed 0.2.x prover (rc3's) passed the fit check by its line. The v0.4 prover now reports
      its version, and Muster takes it only at 0.3.x.
30. **On the testnet** (2026-12-07), `artifacts/msig.bin` deployed immutable at
    `7K9JNgKtJgGng5Ru9LnmiuTk7FmQUYYJVBXsdBtDA96o` (hex
    `5dcbf5e00a19ce528bb84a5cb1448b5a11695379cc2b2b4eb9a789b7d52daff8`), five segments and a header
    in blocks 8768–8776, for 10,044,376 base units at base fees of 8. The header read back names
    image `c0ee6351…888f` and the immutable flag. Checked first: `r0vm --id` of the artifact, and of
    LEZ v0.4.1's `privacy_preserving_circuit.bin` against the testnet's `getProgramIds`, both equal.
    Blocks can come more than three minutes apart there. The wallet CLI gives up on a transaction
    after about 7 minutes as configured (`seq_tx_poll_max_blocks` polls of `seq_poll_timeout`) and
    cannot resume a partial upload, so the funder's `wallet_config.json` was set to 61 polls, about
    30 minutes.
    `live_public04` passed against it the same day, in 412 s, with `MSIG_LIVE_GAS=700000
    MSIG_LIVE_MAX_FEE=8000000 MSIG_LIVE_FUND=16000000 MSIG_LIVE_WAIT_S=1800` and
    `MUSTER_LEZ_VERSION=v0.4.1` (so the test's funder is the v0.4.1 one): Create paid 948,297, an
    Execute refused below threshold 5,606,992 (the whole limit), a 2-of-3 payment 4,631,384. The
    throwaway payer kept the 4,813,327 left over.
    `live_private04` passed there too, in 988 s with real proofs that name no program (D18): a top-up
    proved in 81.4 s, Create in 162.7 s, a deposit in 139.3 s and a 2-of-3 payment in 213.2 s, the
    last three paying 5,749,713, 5,754,474 and 5,751,801 from the group's fee account. One approval was
    refused while proving, and nothing was sent. The run took 35,075,939 from the funder. (These
    proofs ran with debug assertions on; `BENCHMARKS.md` has the plain release build's times.)
    Rotation has not run there yet.
31. **The module's link met two GMPs** (2026-12-07). `lez_msig_v04_module` 0.3.0 compiled, then the
    plugin's link failed: "multiple definition of `__gmp_exception'", both in the one staticlib. It
    holds five static GMPs, 6.2.1 in each of LEZ's four circuit libraries and 6.3.0 in rapidsnark's.
    6.3.0's `realloc.o` needs `__gmp_overflow_in_mpz`, which only 6.3.0's `errno.o` defines, so the
    linker takes that one beside the 6.2.1 one it already has. The flake's `oneGmpErrnoHook` keeps
    6.3.0's `errno.o` alone, and refuses an archive that no longer looks like this. The port's CI did
    not see it: it builds the host and `msig_exec04` with cargo, and no job builds the module package.
    The fixed package loads in `logoscore` 0.3.1: `health` answers 0.3.0 with image `c0ee6351…888f`, and
    `derive` against the testnet reads the same image from the deployed program, `rotates: true`. It has
    not proved a transaction as a hosted module yet.
32. **The hosted prover on v0.4.1** (2026-12-08). `scripts/lez-msig-private-self-test.sh`, moved to
    v0.4.1, passed in a runner built from Muster 0.9.0's tree, over `logos.dev` and a local v0.4.1 zone:
    two runners opened a private 2-of-2, topped it up, created and funded it, approved a payment on the
    card and settled it. 100 s with dev-mode receipts, 611 s with real proofs (`MSIG_REAL_PROOFS=1`; a
    dev-mode zone takes real receipts too). `funder.sh new-account` reads v0.4.1's "initial key". A
    top-up is refused unless the payer also holds its public fee's cap, about 8.05M above the amount.
33. **Nobody could fund a new member from the app** (2026-12-08, exo-dc66). LEZ v0.4.1 admits an
    account no one has used only by its 33-byte initial key. The app showed a shortened address and
    never the key, and the self-test read the key from the log, so every check passed. lez_core 0.8.0's
    `transfer_public` takes no key either. A funding code (`muster:lez/<base58>/<key>`) carries both, and
    `lez_pay` pays one from the member's own account: the payee's native balance declared, its key as
    admission evidence only while it is fresh. On a local zone a transfer cost 4,432 to 4,968 base units.
    Check a flow by the interface alone before releasing it.
    On the public testnet (2026-12-08), from 0.9.1's AppImage on a fresh profile: paid by the funder from
    its code, it paid 0.0015 LEZ back from the panel, for a fee of 4,696.
