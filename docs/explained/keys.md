# Keys

Muster holds several kinds of key. Most grow from one secret on your own computer, and none leaves
it. This page names each key, what it is for, and what you should know about keeping it.

The short version:

- Muster keeps **one keyfile**, `identity.mks`, in your Basecamp profile. Every key Muster uses for
  rooms and for LEZ is either that file's own secret or derived from it.
- **No key is ever sent anywhere**, written to the room's log, shown in an export, or reachable by
  any other module or plugin. Code asks the keystore to sign or decrypt, and never gets the key.
- **There is no recovery phrase.** If the keyfile is lost, so are the keys. Back it up.
- **The keyfile's encryption is weak today.** In practice the file is protected only by its
  permissions. See [Protection](#protection) below.

## Your identity

You have two identities, linked by a signed statement.

| Identity | Curve | Used for |
|---|---|---|
| **Room identity** | Ed25519 for signing, X25519 for encryption | Who you are in a room. Every message you author carries its signature, and keys for a room are encrypted to it. |
| **Authorization identity** | secp256k1 | Signing on chains that use secp256k1: Ethereum transactions and Safe approvals. |

One curve could have served both, but reusing one key for ECDSA signatures and for ECDH key
agreement is unsafe, so they are separate (ADR-010, revisited 2026-08-23). The authorization key
signs a statement naming the room identity, and other members' clients check that statement before
they accept it (`module/src/crypto/binding.nim`). The statement is itself bound to one room and
expires, so it cannot be replayed elsewhere.

Both are in `identity.mks`: the secp256k1 secret and the seed of the room identity.

**Ethereum keys can also live in Basecamp.** Under Basecamp, an Ethereum account can be one you keep
in Basecamp's own wallet (`keystore_module`), approved in Basecamp's Signer. Muster then never holds
that key at all (`module/src/coordination/keystore_approval.nim`).

## LEZ keys

LEZ is Logos's execution zone. Muster uses LEZ accounts in two separate ways, and the two hold
different keys.

### Keys Muster derives

Every LEZ key Muster signs with is derived from the keyfile's secret, one key per *label*:

```
key = HMAC-SHA256(secret, "muster/lez-member-key/v1" ‖ 0 ‖ label ‖ 0 ‖ counter)
```

The counter starts at 0 and counts up until the result is a valid secp256k1 scalar. A different
domain string is used for every other purpose (FROST host keys, for example), so a key for one
purpose can never be derived for another (`childSecret` in `module/src/crypto/keystore.nim`).

| Label | What it is |
|---|---|
| `lez-member/0` | **Your LEZ account**, shown in a room's **Accounts** tab. It pays your fees and your deposits into a multisig, and your funding code points to it. |
| `lez-account/<n>` | One account each time you press **Share a new LEZ account**. A fresh account per share means two multisigs that use your accounts cannot be linked by a shared address. |
| `lez-msig/<create key>` | **Your approval key for one multisig.** A new key per multisig, so your approvals in different multisigs cannot be linked on chain. When you share an account and it is picked as your approval key, that account's key is used instead. |

Nothing records which labels you have used. To find the key behind an account it was shown, your
client derives the candidates and compares (`module/src/crypto/account_labels.nim`). So the keys
can always be rebuilt from the keyfile alone, which is invariant 4.

**On LEZ v0.4.1 a public account's signing key changes with every transaction.** From an account's
secret, LEZ derives a different Schnorr key for each nonce. The account's address is the hash of its
first key's state, a 33-byte value LEZ calls the *initial key* (`module/src/lez/keys04.nim`, held to
vectors LEZ's own code produced). This has two consequences:

- **Paying an account no one has used yet requires its initial key**, because that is what proves
  the address belongs to a key. A Muster **funding code** carries both the address and the initial
  key: `muster:lez/<address>/<initial key>`. A code that was cut short or altered is refused,
  because its key no longer derives its address (`module/src/lez/funding_code.nim`).
- **Each signature commits to the next key**, so a signer has to know its account's current nonce
  before signing.

### Keys the LEZ wallet holds

The **Wallet** page's LEZ accounts are not Muster's. They belong to the official LEZ wallet module,
`lez_core`, which keeps its own wallet with its own keys in its own folder. Muster asks it to send
and to report balances, and never sees its keys (`module/src/wallet/lez_lp.nim`).

**Your LEZ account in a room and your Wallet accounts are different accounts.** To move LEZ from one
to the other, send it like any other payment.

## Keys shared by a group

Two kinds of key are shared by the members of a room or a multisig. Each one is random, made on
one member's computer, and handed to the others encrypted to their room identities.

### A room's epoch keys

Everything posted in a room is encrypted under the room's current **epoch key**
(`module/src/crypto/epoch_crypto.nim`).

- **Epoch 0** is derived from the founder's keyfile and the room's name, so a founder who restarts
  before anyone joins can still read their own room.
- **Each later epoch's key is random.** When a member is admitted or removed, a member draws a new
  key and seals it, in a libsodium sealed box, to each member of the new epoch. The grant is signed
  by the member who made it, and accepted only from a member of the previous epoch.
- **A member admitted at an epoch gets only that epoch's key and later ones**, so they cannot read
  anything from before they joined. A removed member never receives the next key, so they cannot
  read anything after. This is invariant 7.

### A private multisig's group secret

When someone creates a private LEZ multisig, their client draws a random 32-byte **group secret**
and seals it to each member's room identity (`module/src/coordination/msig_room.nim`). From it,
each member's prover derives:

- the multisig's private account and the keys that read its state;
- the **fee account** that pays every private transaction's fee, inside the proof.

Only the members hold it. The chain sees proofs, and never which members exist or who approved.

**Removing a member rotates the multisig.** A remaining member draws a new group secret and seals it
to the members who stay. One transaction then moves the configuration and the whole balance to a
new account derived from it. The removed member keeps the old secret, which now opens an empty,
retired account (design decision D19, `docs/design/lez-msig.md`).

**Adding a member** sends them the current group secret and the multisig's latest state, sealed to
them. If they joined the room *after* the multisig was created, they could not read its
announcement, which is sealed under an older epoch key. So the client of whoever proposed the add
also sends them the multisig's record again under the current key: its setup, the account's
disclosure, the members' key proofs, its configuration changes and the proposals still open. Each
record is sent exactly as the room holds it, still signed by its own author. Payments already
finished are not sent (`exo-5a52`, `msig_late_join_test`).

## Where the keys live

| What | Where | Who can use it |
|---|---|---|
| `identity.mks`: the secp256k1 secret and the room identity's seed | `muster_module`'s data folder in your Basecamp profile, under `~/.local/share/Logos/LogosBasecamp/` on Linux | Muster's module, through the keystore. No other module, plugin or UI code gets a key. |
| The LEZ wallet's keys | `lez_core`'s own folder in the same profile | `lez_core` |
| Ethereum keys kept in Basecamp | `keystore_module`, behind Basecamp's Signer | Basecamp, with your approval for each signature |
| Epoch keys, group secrets | Not stored. Rebuilt on each start from the room's log and your keyfile. | Muster's module |

The keystore is an interface (`module/src/crypto/keystore.nim`) whose operations are *sign*,
*decrypt*, *derive the public key* and *produce a binding*. It has no "get the key" operation, so
code above it cannot copy a key out. A hardware key such as a Keycard can be fitted behind the same
interface.

## Protection

**The keyfile is encrypted, but in practice it is protected only by its file permissions.**

- It is encrypted with a key derived from a passphrase by Argon2id, using libsodium's interactive
  parameters: 2 passes over 64 MiB (`module/src/crypto/sodium.nim`).
- The passphrase is `MUSTER_KEY_PASSPHRASE` from the environment. If that is not set, it is a
  default value in Muster's public source code.
- The file is written owner-only (mode 0600) from its first byte, and replaced atomically.

So **anyone who can read the file can use your keys**. Holding the identity in Basecamp's own
keystore was planned (epic exo-833), but is on hold: Basecamp's released modules lack what it
needs. The claims registry lists this as an exposed gap: "The identity file is sealed under a
passphrase built into Muster".

A second gap in the same registry is that **any module loaded beside Muster in Basecamp can act as
you in your rooms**, because Basecamp does not yet restrict which modules may call which.

## Losing or moving keys

- **Back up `identity.mks`.** To find it on Linux, run
  `find ~/.local/share/Logos -name identity.mks`. Keep the copy as private as the original.
- **There is no recovery phrase and no export in the app.** If the file is lost and there is no
  backup, your room identity, your LEZ account, your approval keys and your access to every
  private multisig are lost with it.
- **A multisig survives losing one member's keys** if the others still reach its threshold. They
  can then remove the lost member, which rotates a private multisig.
- **Moving to a new computer** means copying the file into the new profile before Muster starts
  there for the first time. Otherwise Muster mints a new identity, which no room knows.

## Assumptions

These hold only if the following do:

- **Your computer is not compromised.** Anything that can read your files or Muster's memory can
  use your keys.
- **The cryptographic libraries are sound:** libsodium (Ed25519, X25519, sealed boxes, AEAD,
  Argon2id) and libsecp256k1, through nim-secp256k1.
- **The randomness is sound.** Group secrets, epoch keys and create keys come from the operating
  system's random source.
- **The LEZ prover is sound:** RISC Zero's zkVM and LEZ's privacy circuit. A private multisig's
  privacy rests on its proofs revealing nothing beyond what they claim.
- **FROST is demonstration-grade.** Muster's FROST code passes the draft BIP's test vectors, but it
  is not constant-time (`module/src/frost/`), so it must not hold real value.
