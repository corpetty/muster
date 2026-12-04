# lez04/host/tests/

`v04_state.rs`: the program on LEE v0.4 state, no sequencer. Create on a fresh PDA, pay 2 of 3, nothing before create, the account check, windows, a spend under a limit. Refusals matched by MsigError code.

`v04_private_fee.rs`: D17 on LEE v0.4 state, dev-mode proofs. The group's fee account (from the GMS, witnessed
`FeeOnly`) pays a private Create's fee; without its authorization key it cannot; the PDA cannot pay its own.

`v04_private.rs`: the private posture end to end, dev-mode proofs: the group's fee account topped up
from a public account (which declares and pays that fee publicly, LEZ v0.4.1), a private Create, a deposit
from a public account, a 2-of-3 payment to a public payee, every step's fee from the group's fee
account; below threshold and a spent nonce refused while proving.

`v04_private_inbound.rs`: deposits from outside the group: Create registers the vault's recovery
binding, an outsider pays the vault's address publicly, the group finds the deposit (`inbound`) and
collects it while paying out (`claim`), once only; an unbound vault cannot be paid publicly.

`v04_private_payee.rs`: a private vault paying a PRIVATE payee: the credit sealed to its `Recipient`
and published, the payee's address nowhere in the transaction, only the payee opening it, the payee
claiming it in its own proof with the fee out of the credit.

`v04_private_call.rs`: a private Call: the native program at the vault's own balance (`rows[0]`), the
seed authorizing the vault inside the proof, a public payee credited; a target outside the allowlist
refused while proving.

`v04_undisclosed.rs`: D18. The program deployed through the loader (segments, then an immutable
header); a private Create proved undisclosed names no program and lands; a claim against a header the
zone never saw is refused.

`v04_rotation.rs`: D19 (exo-3dc), on the one v0.4 guest (`artifacts/msig.bin`), dev-mode proofs. A
2-of-3 removes carol: the old fee account swept to the successor's (a transaction before), then ONE
transaction retires the vault, the successor (new create key, new group secret) adopts the config
without her and receives the whole balance; carol cannot derive or decrypt the successor; the retired
vault refuses a payment; a late deposit is swept forward; carol cannot spend at either vault; the
remaining two pay; an outsider can pay the successor's address (its binding registered).
A second test: an outsider pays the RETIRED vault's address publicly (its binding), and one sweep
collects the deposit and forwards it (`sweep_tx_collecting`).

`v04_fee_bound.rs`: every private step's measured fee (and a top-up's declared cap) within the bound a
client judges a fee account and a payer against before anything is built (`private_fee_bound`,
`top_up_fee_bound`: PRIVATE_EFFECT_CYCLES_BOUND and PRIVATE_TX_BYTES_BOUND, which the executor
refuses to exceed, `fee-over-bound`), priced at 9/9; and the bounds as the formulas Muster's
`lez/msig_gas.nim` mirrors.

`v04_gas.rs`: what every step meters (Create, Execute of a transfer or a config change, Queue,
ExecuteQueued, Spend; across members and approvals), as the sequencer meters it. `MSIG_GAS_OUT`
writes `module/tests/vectors/lez-msig/v04-gas.json`, which Muster's per-step gas limits are held to.

`live_public04.rs`: the same program against a real v0.4 standalone sequencer
(`MUSTER_LEZ_VERSION=v0.4.1 infra/lez/localnet.sh`, then `deploy`): create on a fresh PDA,
below threshold, a 2-of-3 payment, every transaction paying its fee. Skipped unless
`MSIG_LIVE_RPC` and `MSIG_LIVE_PROGRAM` are set. On a funded devnet: `MSIG_LIVE_FUND`,
`MSIG_LIVE_GAS` and `MSIG_LIVE_MAX_FEE` keep the payer's fees small (a refusal burns its whole
gas limit), `MSIG_LIVE_WAIT_S` waits out minute-long blocks, `MSIG_LIVE_CREATE_ONLY` stops after
Create. Passed on the 0.4.0-rc3 devnet, 2026-11-20, and on a local v0.4.1 zone, 2026-12-04
(`docs/labbook/lez-v04-port.md`).

`live_private04.rs`: the private posture against a real v0.4 sequencer: a fee-account top-up from a
public account (its fee declared and paid publicly by that account, v0.4.1), a private Create, a deposit, below threshold refused while proving, a 2-of-3 payment
to a public payee. Every fee in the proof, priced from `getFeeState` (`private_reserve`) and paid to
the zone's fee inbox, measured by size (`Msig::with_fee_pricing`, v0.4.1); proved undisclosed (D18)
when the program is immutable. Skipped unless
`MSIG_LIVE_RPC` and `MSIG_LIVE_PROGRAM` are set; `RISC0_DEV_MODE=1` only against a dev-mode zone.
Passed on a local 0.4.0-rc3 zone, 2026-11-20, on the devnet with real proofs, 2026-11-21, and on a
local v0.4.1 zone (dev-mode), 2026-12-04
(`CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS=true cargo test --release …`; labbook
`docs/labbook/lez-v04-port.md` trap 13).

`live_exec04.rs`: the executor's JSON surface against a real v0.4 sequencer, as Muster calls it:
derive, a top-up and a deposit signed outside the executor, Create (binding the vault), an outsider's
public payment listed by `inbound` and collected by the next exec, 1 of 2 answered `refused` with
its code, 2 of 3 paying a public payee, 2 of 3 paying a private payee (`recipients`) whose credit it
finds, opens and claims on chain, scan reading both newest notes back. The payer signs as a v0.4.1
keystore would: `payerNext` in the request, an `{authData, next}` witness to `send`. Passed on a
local 0.4.0-rc3 zone, 2026-11-21, and on a local v0.4.1 zone, 2026-12-04.
