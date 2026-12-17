# Invariants

Muster's design rests on ten rules. Breaking any of them is a bug, whatever the tests say. They
are stated in the repository's `CLAUDE.md`.

For each rule, this page says what it means, how the code keeps it, what checks it, and what it
assumes or does not cover.

**How a rule is checked.** Most rules have a *typed specification* in `contracts/specs/`. A
specification states the rule as acceptance criteria, each held by a *probe* in
`module/tests/probes/`. A probe tries to break the rule against the real code, or against a model of
it where the page says so. `scripts/grade-specs.sh` grades every specification, and
`module/tests/run-suite.sh probes` runs every probe. The invariant tests are append-only: a test
may be added, never weakened.

---

## 1. You sign what you reviewed, re-derived on your own machine

**The rule.** Members review an *effect*: what the action does, in meaningful terms, such as "pay
1,200 to this account from the vault". What gets signed is its *materialization*: the exact bytes,
such as a Safe transaction hash. Each client computes the materialization itself from the effect,
and refuses on any mismatch. No setting can turn this off.

**Why.** The large multisig losses (Bybit, WazirX) happened because what signers were shown was
not what they signed.

**How it is kept.**
- **Each client computes what it signs.** On the path a real approval takes, it runs the action's
  driver on the effect it read from the room's log (`canonicalize`, in
  `module/src/coordination/live.nim` and `attest.nim`). It never signs bytes that arrived with a
  proposal.
- **The core re-checks a claimed materialization** against the effect, and refuses a mismatch
  (`reviewAndCheck`, `module/src/intents/materialization.nim`). Every driver must pass this in the
  conformance suite (`module/src/drivers/conformance.nim`), including with a tampered effect.
- **The card shows the decoded action from the exact bytes** an approval signs. For a LEZ
  multisig, an action the card cannot decode is shown as unknown, never guessed.

**Checked by.** Specification `derived-exo-8e7`: `probe_materialization_derivation_agrees`,
`probe_materialization_mismatch_refused` and `probe_config_reachability_stepper`, which finds that no
configuration reaches a path around the check.

**Assumes.** The driver's code is right about what the bytes mean. A wrong driver re-derives the
wrong bytes consistently. Drivers are reviewed code inside Muster and pass the conformance suite,
but nothing proves a driver correct.

---

## 2. A signature is worthless anywhere else

**The rule.** Every signing payload commits to four things:
- the **environment**: which chain or zone;
- the **account**: which multisig or Safe;
- the **slot**: which proposal, for example its nonce;
- an **expiry**.

A signature collected under one context fails verification under any other, and an expired payload
is refused.

**How it is kept.**
- **The payload encoding** puts all four inside the deterministic bytes that are signed
  (`module/src/intents/signing_payload.nim`).
- **On the live path**, a chain's own signature often cannot carry extra context: a Safe owner
  signs the bare Safe transaction hash. So every in-app approval *also* carries a Muster
  attestation from the same key over the context, the materialization and the provenance record
  (`module/src/coordination/attest.nim`). Every member re-derives that payload from the room's log,
  and an approval counts only when its attestation verifies.
- **The identity binding**, which links your two keys, is bound to one room and expires too
  (`module/src/crypto/binding.nim`).

**Checked by.** Specification `derived-exo-307`: `probe_replay_binding_field_binds`,
`probe_replay_binding_context_stepper` and `probe_replay_binding_expiry_rejected`. Specification
`derived-exo-ef1` holds it on the live path: `probe_live_context_stepper`,
`probe_live_attestation_binds` and `probe_live_refusal_stepper`.

**Note.** `signing_payload.nim` signs with a keyed hash as a stand-in. The property is what the
payload commits to, and holds whatever the signature scheme. The live path uses real keys.

---

## 3. Plugins never sign, never hold keys, never touch the network

**The rule.** A plugin may only produce typed blocks of content, such as text, an amount or a
choice, for the host to render. There is no plugin canvas.

**How it is kept.** A plugin is a pure function, declared `{.noSideEffect.}`. Nim's compiler then
refuses any plugin that does input or output, opens a network connection, or touches global state.
The host grants a plugin one operation, emitting a block, and accepts only typed blocks back
(`module/src/plugins/plugin.nim`).

**Checked by.** Specification `derived-exo-51e`: `probe_plugin_key_access_blocked`,
`probe_plugin_network_blocked`, `probe_plugin_output_typed_only` and
`probe_plugin_sign_unreachable_stepper`.

**Note.** No plugin system ships yet. This is the sandbox any future plugin will run in. Separately,
*other Logos modules* loaded beside Muster in Basecamp are not plugins and are not sandboxed by
Muster. Basecamp does not yet restrict which modules may call which, so any module loaded beside
Muster could act as you in your rooms (a known gap in the claims registry).

---

## 4. State is re-derived from the log, never stored on its own

**The rule.** Everything Muster shows about a room, such as who is a member, what is proposed, what
was approved or settled, and which accounts exist, is a function of the room's log plus your keys:
`state = reduce(log)`. Nothing is kept that cannot be rebuilt from them. Folding the same message
twice, or messages in another order, gives the same state.

**Why.** Members receive messages at different times, sometimes twice, sometimes out of order. If
state followed arrival order, members could disagree about whether something was approved.

**How it is kept.**
- **The log** is content-addressed and hash-linked: each entry's id is a hash of its content
  (`module/src/log/log.nim`).
- **Every view folds the log** in a canonical order, never in arrival order.
- **Folding is idempotent.** An entry already folded changes nothing.
- **Keys too are rebuilt.** Epoch keys and group secrets are re-opened from the grants in the log,
  and derived keys are re-derived from the keyfile.
- **A room's copy is kept on your machine**, still sealed, so a room outlives the store node's
  copy of it.

**Checked by.** Specification `derived-exo-548`: `probe_reducer_idempotent`,
`probe_convergence_reorder_stepper`, which reorders and duplicates messages, and
`probe_state_cold_start_matches`, which rebuilds state from scratch and compares.

**Not yet.** Rebuilding on start is not incremental: it refolds the whole log.

---

## 5. The same value always encodes to the same bytes

**The rule.** On any path that leads to a signature, one value has exactly one encoding. Muster uses
CBOR's deterministic encoding (CDE) with these rules:
- maps sorted bytewise by key;
- the shortest integer form;
- no indefinite lengths;
- no floating-point numbers.

Every hash is over a domain-separated *hash-input record*, never over bytes simply joined together.

**Why.** If two clients could encode the same value differently, they would sign different bytes.
And Logos's own transport encoding is not canonical, so Muster cannot rely on it.

**How it is kept.**
- **A deterministic CBOR encoder** (`module/src/dcbor/dcbor.nim`) produces the encodings, and
  refuses to decode non-canonical input.
- **Every signing-path hash** goes through a typed hash-input record that names its domain
  (`module/src/hashing/hash_input.nim`). So a hash made for one purpose can never be mistaken for
  another.

**Checked by.**
- Specification `derived-exo-d7c`: `probe_cde_map_order_stepper`, `probe_cde_shortest_int`,
  `probe_cde_reencode_stable` and `probe_cde_rejects_noncanonical`.
- Specification `derived-exo-449`: `probe_hash_domain_separation` and
  `probe_hash_input_record_stepper`.

**What may change.** *Which* scheme names a payload's schema is versioned. Every payload carries a
`profile` and a `schema-id`, which today are hand-assigned (`muster.event.*.v1`). Logos's draft
schema format can replace them when it is ratified (ADR-009). Changing that must never weaken
rule 2.

---

## 6. The core never interprets what a signer contributes

**The rule.** A contribution is the bytes a member adds to an action, such as a signature, a vote
receipt or a FROST round. The coordination core never looks inside one. A *driver* does, for its own
kind of account. Everything about how an action is agreed is what the driver describes, not
anything coded into the core:
- how many rounds it takes;
- what is signed;
- the threshold;
- what counts as final.

**Why.** It is what lets one room coordinate a Safe, a Bitcoin multisig, a LEZ multisig, FROST or a
bill split, without the core knowing any of them.

**How it is kept.** A driver implements one interface (`module/src/drivers/`):
- `describe`: its rules for agreeing;
- `canonicalize`: effect to signable bytes;
- `verifyContribution`: whether a contribution counts.

Every driver must pass the same conformance suite before its features merge
(`module/src/drivers/conformance.nim`, run by `tests/conformance_test.nim`).

**Checked by.** Specification `derived-exo-2dc`: `probe_core_matches_describe`,
`probe_core_opaque_routing_stepper` and `probe_driver_swap_stepper`, which swaps drivers under the
core and checks the core's behaviour follows the driver's description.

---

## 7. Membership epochs are real

**The rule.** Adding a member moves the room to a new epoch, and the new member cannot read
anything from earlier epochs. Removing a member also moves to a new epoch, and they cannot read
anything after it.

**How it is kept.** Each epoch has its own encryption key, and a new member receives only the keys
from their epoch on. [Keys: A room's epoch keys](keys.md#a-rooms-epoch-keys) has the details.
- **Grants are signed** by the member who made them, and accepted only from a member of the epoch
  before.
- **Nothing on the room's topic names a member.** A join request is sealed to a key the room
  announces, each grant is sealed whole to one member, and envelopes carry no epoch number.

**Checked by.** Specification `derived-exo-525`: `probe_epoch_new_member_disjoint`,
`probe_epoch_removal_immediate` and `probe_epoch_membership_stepper`.

**What it does not cover.**
- **A store node sees metadata:** which topic is active, and the timing and size of messages. It
  does not see their content or who is in the room (a known gap).
- **This epoch scheme is a stand-in** until Logos's chat module, which uses MLS, supports
  persistence and removal. It sits behind an interface built to be swapped.
- **A member added to a LEZ multisig after it was announced** is sent its record again by a member
  (`exo-5a52`): the announcement and what goes with it, each signed by its original author and
  re-sealed under the current epoch's key, so the new member can act in it. This is a member's
  deliberate disclosure to someone the multisig itself just admitted, not a weakening of the
  epoch boundary. The new member still cannot open anything sealed before they joined, and is
  sent nothing else from then: not the room's chat, and not the multisig's finished payments
  (`msig_late_join_test` §3).

---

## 8. No server, no telemetry

**The rule.** Muster has no server of its own and reports nothing anywhere. The infrastructure it
uses (message store nodes, chain RPC endpoints, LEZ sequencers) is untrusted, and the user can
replace every piece of it.

**How it is kept.**
- **Every destination is a setting** you can see and change, including its default. The defaults
  are Logos's `logos.dev` message network, the public LEZ testnet, and your own Ethereum chain
  settings in Basecamp.
- **Nothing a store node or endpoint returns is trusted on its own.** Messages are verified
  against their authors' signatures and the room's epoch keys. Chain reads that matter are
  re-checked: proof-checked Ethereum balances, a payment confirmed from the payee's own node, and
  a LEZ multisig's state read back before a vote.
- **The client holds all of its own state**, so it works offline from its own copy.

**Checked by.** Specification `derived-exo-8dc`: `probe_endpoint_disclosure_stepper`,
`probe_default_substitution_stepper`, `probe_adversarial_store_node`,
`probe_outbound_request_conservation` and `probe_offline_cold_start_stepper`.

**Note.** "Proof-checked" Ethereum balances are checked against a state root. They are not yet
trustless from end to end, because that needs a beacon light client (a known gap).

---

## 9. What Muster says about a member is only what that member disclosed

**The rule.** The client grades readiness, offers and holdings against *your own* keys and
holdings. Nothing reveals which other member holds what. Members are always named: inside the
room, you know who approved, declined or shared, and nothing names them outside it.

**How it is kept.**
- **A member's account or address appears in a room only after they share it,** as an event they
  author and sign, which they can retract (`module/src/coordination/member_accounts.nim`).
- **Readiness and offers** are computed for the local member only (`module/src/intents/disclosure.nim`).
- **Anonymous membership was retired** (ADR-015). Bringing it back would need a new decision record.

**Checked by.** Specification `derived-exo-45e`: `probe_disclosure_requires_act`,
`probe_offers_about_me_only`, `probe_catalogue_no_leak`, `probe_no_fabricated_access`,
`probe_no_score`, `probe_offer_rows_match_flow` and `probe_unknown_preserved`.

---

## 10. Nothing is signed whose inputs can't be accounted for

**The rule.** Every signing payload commits to a *provenance record*. For each input that reached the
signed bytes, the record names:
- its class: a plugin block, a contribution a driver interpreted, a read from outside, or a message
  from a peer;
- its position in the log;
- the account that contributed it.

Signing is refused when any input's origin cannot be accounted for.

**Why.** Rule 1 proves the bytes match the effect, but not where the effect's inputs came from.
Correctly derived bytes built on data of unknown origin would pass rule 1.

**How it is kept.**
- **The record is a fold over the log**, like all state, and is scoped to the membership epoch of
  the entries it describes. So a later member cannot read earlier lineage through it.
- **Building it refuses** an input with no accounted origin (`trySign`,
  `module/src/intents/provenance.nim`).
- **On the live path**, the attestation from rule 2 commits to the record. An approval whose
  attestation does not verify over the record that every member re-derives is not counted
  (`module/src/coordination/attest.nim`).
- **A read from outside**, such as a fiat exchange rate or a chain's nonce, is recorded in the room
  as an event before anyone approves. Otherwise every approval is refused as resting on an input
  nobody can account for.

**Checked by.**
- Specification `derived-exo-3a1`: `probe_provenance_binds`, `probe_provenance_coverage_stepper`,
  `probe_provenance_refusal_stepper`, `probe_provenance_epoch_scope_stepper`,
  `probe_provenance_identity_disclosure_stepper` and `probe_provenance_cold_start_matches`.
- Specification `derived-exo-ef1` holds it on the live path: `probe_live_coverage_stepper`,
  `probe_live_attestation_count_stepper` and `probe_live_unattested_grade_stepper`.

---

## What the rules do not promise

The claims registry, `contracts/claims/registry.json`, lists every known gap. The main ones:

- **The store node sees the room's activity pattern:** when people post, and how much. Not what
  they say.
- **The chain records signers forever** for a public multisig or a Safe. A private LEZ multisig
  shows proofs instead.
- **Nothing makes anyone pay their share of a split.** Muster records who agreed and who paid, and
  cannot compel payment.
- **FROST's arithmetic is demonstration-grade**, not constant-time.
- **The keyfile is protected only by its file permissions** in practice, and **any module loaded
  beside Muster can act as you**. [Keys: Protection](keys.md#protection) has more.
- **Muster has not been audited.**
