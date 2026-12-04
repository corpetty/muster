## LEZ v0.4.1's public-account keys (exo-0d3): a public account's key rotates with every
## transaction it signs. Pure: the caller (the keystore, `crypto/keystore.nim`) holds the secret.
## Read from lee/state_machine/src/signature/{signing_keys,schnorr,scheme}.rs and
## lee/state_machine/core/src/{account,signing_key}.rs at v0.4.1, and held to
## tests/vectors/lez-msig/v04.json, which LEZ's own crates generated
## (programs/lez-msig/lez04/host/src/bin/msig_vectors04.rs).
##
##   key seed      SHA-256("/LEE/v0.3/KeySeed/" padded ‖ secret ‖ key type (0, Schnorr) ‖ nonce u128 LE)
##   key           the first of SHA-256("/LEE/v0.3/KeyGen/Schnorr/" padded ‖ seed ‖ ctr), ctr 0..255,
##                 that is a valid secp256k1 scalar; its x-only BIP-340 key
##   key state     0 (Schnorr) ‖ SHA-256("/LEE/v0.3/KeyCommitment/Schnorr/" ‖ x-only key): 33 bytes,
##                 what the account stores and what a witness names as its next key
##   account id    SHA-256("/LEE/v0.3/AccountId/Public/" padded ‖
##                         SHA-256("/LEE/v0.3/AccountId/Public/Schn/" ‖ commitment at nonce 0))
##   auth data     BIP-340 signature (64) ‖ x-only key (32); at nonce 0 the initial key state first
##                 (33 bytes), which the zone checks names the account
## The secret is the account's root: a member's LEZ key's own 32 bytes, which the keystore holds and uses
## through `Keystore.lezMemberKeyState04` (a key state at a nonce) and `Keystore.lezMemberAuth04` (a
## witness's authentication data); it never leaves the keystore.

import stint
import ../hashing/sha256
import ../bitcoin/keys as btckeys

const
  KeySeedPrefix = "/LEE/v0.3/KeySeed/"
  KeyGenPrefix = "/LEE/v0.3/KeyGen/Schnorr/"
  KeyCommitPrefix = "/LEE/v0.3/KeyCommitment/Schnorr/"
  AccountIdPrefix04 = "/LEE/v0.3/AccountId/Public/"
  AccountIdSchnorrPrefix = "/LEE/v0.3/AccountId/Public/Schn/"
  SchnorrKeyType* = 0'u8
  KeyStateLen* = 33

proc pad32(s: string): seq[byte] =
  doAssert s.len <= 32
  result = newSeq[byte](32)
  for i, c in s: result[i] = byte(c)

proc keySecret04*(secret: openArray[byte], nonce: UInt128): seq[byte] =
  ## The account's BIP-340 secret key at `nonce`.
  doAssert secret.len == 32, "a public account's secret is 32 bytes"
  let seed = sha256(pad32(KeySeedPrefix) & @secret & @[SchnorrKeyType] & @(nonce.toBytesLE()))
  for ctr in 0 .. 255:
    let cand = @(sha256(pad32(KeyGenPrefix) & @seed & @[byte(ctr)]))
    if btckeys.validSecret(cand): return cand
  raise newException(ValueError, "no valid key among 256 candidates")

proc keyState04*(xonly: openArray[byte]): seq[byte] =
  ## A Schnorr key's 33-byte key state: its type, then its commitment.
  doAssert xonly.len == 32
  @[SchnorrKeyType] & @(sha256(pad32(KeyCommitPrefix) & @xonly))

proc keyStateAt04*(secret: openArray[byte], nonce: UInt128): seq[byte] =
  keyState04(btckeys.xonlyPubKey(keySecret04(secret, nonce)))

proc accountIdOfKeyState04*(initial: openArray[byte]): seq[byte] =
  ## The public account whose nonce-0 key state is `initial` (AccountId::for_initial_key).
  if initial.len != KeyStateLen or initial[0] != SchnorrKeyType:
    raise newException(ValueError, "an initial key is a 33-byte Schnorr key state")
  let keyHash = sha256(pad32(AccountIdSchnorrPrefix) & @(initial[1 .. 32]))
  @(sha256(pad32(AccountIdPrefix04) & @keyHash))

proc accountId04*(secret: openArray[byte]): seq[byte] =
  ## The public account `secret` holds on LEZ v0.4.1.
  accountIdOfKeyState04(keyStateAt04(secret, 0.u128))

proc authData04*(secret: openArray[byte], nonce: UInt128, signed: openArray[byte]): seq[byte] =
  ## The witness entry's authentication data at `nonce` over `signed` (the message bound to the
  ## zone and every signer's next key). Zero aux randomness, so a signature is reproducible.
  let sk = keySecret04(secret, nonce)
  let pk = btckeys.xonlyPubKey(sk)
  if nonce == 0.u128: result = keyState04(pk)
  result.add btckeys.schnorrSign(sk, signed, newSeq[byte](32))
  result.add pk

proc authDataSigns04*(auth, signed: openArray[byte]): bool =
  ## Whether `auth` (96 bytes, or 129 with the initial key first, which must be its key's) is a
  ## BIP-340 signature over `signed` by the key it reveals.
  var rest: seq[byte]
  case auth.len
  of 96: rest = @auth
  of 129:
    rest = @(auth[33 .. ^1])
    if @(auth[0 ..< 33]) != keyState04(rest[64 .. 95]): return false
  else: return false
  btckeys.schnorrVerify(rest[0 ..< 64], signed, rest[64 .. 95])
