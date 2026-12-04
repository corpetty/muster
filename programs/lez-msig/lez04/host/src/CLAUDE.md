# lez04/host/src/

`msig_host04`: one multisig at its placement, `Msig`.
- Public posture: the account, the envelope, the public actors a transaction declares, admission
  evidence for a fresh public PDA, the public message.
- Private posture (exo-05f): `Msig::private` derives the PDA's keys and the fee account's (D17,
  `fee_derivation_id`) from the group secret.
  - `private_tx` proves an instruction over the PDA; `private_tx_sealed` pays private payees, each
    credit to one of the given `Recipient`s sealed to it and published; `deposit_tx` proves a public account's
    deposit into the vault.
  - Each pays its fee in the proof from the fee account, witnessed `FeeOnly` (`PrivateFee`).
  - `top_up_fee_tx` proves a public account's top-up of the fee account; on LEZ v0.4.1 that account
    declares and pays the transaction's fee publicly (`Fee::Declared`), since a fee account with no
    note cannot give the fee fallback a transaction with a public debit needs. A group still needs
    no funds of its own to start.
  - `with_fee_pricing(exec, stor)`: every in-proof fee measured (cycles and charged bytes, the proof
    at LEZ's `PROOF_BYTES`) and priced at those ceilings; `Proven::fee` is what was paid.
  - `decrypt` / `decrypt_fee` read the new notes back. A note's commitment is not in the same
    `PrivateAction` as its ciphertext, so a decrypted account is matched against every commitment
    the transaction makes.
- `private_tx_with(…, Extras)`: payees sealed to, recovery bindings registered, deposits collected.
  `vault_binding` (registered at Create) lets anyone pay the vault's address publicly; `inbound` finds
  such a deposit in a publication, `claim` collects it in the next private transaction.
- `with_undisclosed(header, proof)` (D18): private executions claim only that some immutable
  program ran, against the header's mirror commitment.
- `Proven` holds a proof unsigned: `hash(zone, next)` is what a public payer signs in its own
  keystore (LEZ v0.4.1: bound to the zone and to the key it rotates to); `signed(zone, signers)`,
  `signed_by(zone, secrets)` / `with_signatures(zone, entries)` make the transaction, the last
  checking each `{auth_data, next}` entry's signature (`signs`).
- `fee_inbox`, `private_reserve(cycles, bytes, exec, stor)` (LEZ's private fee), `PRIVATE_TX_BYTES_BOUND`,
  `vault_balance`, `native_state`.
- D19 (exo-3dc): `rotate_tx` proves a rotation over both private PDAs (the old retired, the successor
  created with the balance), `sweep_tx` forwards a late deposit, `fee_sweep_tx` moves the old fee
  account into the successor's first. `paying_fees_of` pays an old account's transactions from the
  successor's fee account;
  `stored_of` reads a retired record; `Proven::note_of` reads the successor's note. `exec.rs` has no
  rotation mode yet (Muster's follow-up).
- `exec.rs`: `exec_request(json) -> json`, the executor on 0.4. It has v0.3's surface (derive / exec /
  fund / scan / send) plus `feeNote` → `feePost` and a `topup` mode; it prices each fee from
  `getFeeState` at the measured size, proves undisclosed when the program is immutable, and proves only
  for its one guest's image (`wrong-program` otherwise). LEZ v0.4.1: `fund`/`topup` take `payer` and
  `payerNext` and answer `zone`; `send` takes `{authData, next}` witnesses. An exec reads the zone's state
  of every public actor the proof declares (`Msig::private_public_actors`: a payee's balance, or each
  of a Call's rows but the vault under its row's program, exo-0db). `bin/msig_exec04` is its CLI.
