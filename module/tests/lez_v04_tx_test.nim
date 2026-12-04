## LEZ v0.4.1 public transactions in Nim (roadmap M3, exo-0d3.9), held byte for byte to
## tests/vectors/lez-msig/v04.json, which LEZ's own crates generated
## (programs/lez-msig/lez04/host/src/bin/msig_vectors04.rs):
##   0. the payer's key schedule (lez/keys04.nim): its key and key state at each nonce, its
##      account id from its nonce-0 key state;
##   1. a lez-msig Create on a fresh public PDA, paid at nonce 0: the actors (each with its
##      authority), the admission evidence, the payer's nonce and the fee; the message, its hash,
##      the value signed in the zone (bound to the payer's next key), LEZ's witness entry (the
##      initial key, a signature, the key) verifying over it, the signed transaction, its hash and
##      LeeTransaction::Public;
##   2. a 2-of-2 payment at nonce 1: the multisig's actor and both native balances, sorted as a
##      map; the approvals re-signed here with the generator's aux, so the envelope matches too;
##   3. the keystore's own witness for each verifies over the same value.
## Needs the secp closure.

import std/[json, options, strutils, os, sequtils]
import stint
import ../src/lez/msig
import ../src/lez/tx as leztx
import ../src/lez/keys04
import ../src/wallet/lez_msig_chain
import ../src/bitcoin/keys as btckeys

proc hb(s: string): seq[byte] =
  for i in 0 ..< s.len div 2: result.add byte(parseHexInt(s[2*i .. 2*i+1]))
proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)

let v = parseJson(readFile(currentSourcePath.parentDir / "vectors" / "lez-msig" / "v04.json"))
let program = hb(v["program"].getStr())
let ck = hb(v["createKey"].getStr())
let a = multisigPublic(program, ck)
doAssert hexOf(a) == v["multisig"].getStr(), "the public PDA is unchanged on v0.4"
let payerSecret = hb(v["payerSecret"].getStr())
let lezZone = hb(v["zone"].getStr())

block:
  for k in v["keys"]:
    let n = parse(k["nonce"].getStr(), UInt128)
    doAssert hexOf(btckeys.xonlyPubKey(keySecret04(payerSecret, n))) == k["key"].getStr(), "the key at " & $n
    doAssert hexOf(keyStateAt04(payerSecret, n)) == k["keyState"].getStr(), "the key state at " & $n
  doAssert hexOf(accountId04(payerSecret)) == v["create"]["payer"].getStr()
  echo "0. the key schedule: each nonce's key and key state, the account from its nonce-0 key OK"

let secrets = @[fill(1), fill(2)]
let keys = secrets.mapIt(btckeys.xonlyPubKey(it))
let zone = fill(0x2e)

proc check(name: string, vec: JsonNode, ins: MsigInstruction) =
  let payer = hb(vec["payer"].getStr())
  let nonce = parse(vec["nonce"].getStr(), UInt128)
  doAssert hexOf(btckeys.xonlyPubKey(keySecret04(payerSecret, nonce))) == vec["payerKey"].getStr()
  let next = keyStateAt04(payerSecret, nonce + 1.u128)
  doAssert hexOf(next) == vec["next"].getStr(), name & ": the key it rotates to"
  let m = LezMessage4(
    root: LezActor(account: a, program: program),
    message: envelopePublic(ck, ins),
    actors: msigActors(program, a, ins),
    nonces: @[(account: payer, nonce: nonce)],
    fee: some(LezFee(payer: payer, gasLimit: 2_000_000, tip: 7, maxFee: 134_400_000.u128)),
    evidence: msigAdmission(program, ck, ins))
  doAssert hexOf(messageBorsh(m)) == vec["message"].getStr(), name & ": the message's borsh"
  doAssert hexOf(messageHash(m)) == vec["hash"].getStr(), name & ": the message's hash"
  let signed = messageWithKeys(m, lezZone, @[next])
  doAssert hexOf(signed) == vec["signed"].getStr(), name & ": the value signed in the zone"
  let auth = hb(vec["authData"].getStr())
  doAssert authDataSigns04(auth, signed), name & ": LEZ's witness verifies over our value"
  doAssert auth.len == (if nonce == 0.u128: 129 else: 96), name & ": the initial key only at nonce 0"
  let ws = @[LezWitness4(authData: auth, next: next)]
  doAssert hexOf(publicTxBorsh(m, ws)) == vec["tx"].getStr(), name & ": the transaction"
  doAssert publicTxHash(m, ws) == vec["txHash"].getStr(), name & ": its hash"
  doAssert hexOf(leeTxPublic(m, ws)) == vec["leeTx"].getStr(), name & ": LeeTransaction::Public"
  let mine = authData04(payerSecret, nonce, signed)
  doAssert authDataSigns04(mine, signed) and mine[0 ..< mine.len - 96] == auth[0 ..< auth.len - 96] and
           mine[^32 .. ^1] == auth[^32 .. ^1], name & ": our witness signs the same value with the same key"

block:
  let config = MsigConfig(members: keys.mapIt(MsigMember(key: it, roles: RoleAll, weight: 1)), threshold: 2,
                          openExecution: true, actions: ActAll)
  check("create", v["create"], MsigInstruction(kind: ikCreate, zone: zone, config: config))
  echo "1. a Create on a fresh PDA, admitted by evidence, paid at nonce 0: every byte matches LEZ's OK"

block:
  let p = MsigProposal(multisig: a, zone: zone, epoch: 0, nonce: 0,
                       action: MsigAction(kind: akTransfer, to: fill(0x0e), amount: 1200.u128),
                       expiresMs: 1_800_000_000_000'u64, proposer: keys[0])
  let am = approveMsg(proposalId(p))
  var approvals: seq[MsigSigned]
  for s in secrets: approvals.add MsigSigned(key: btckeys.xonlyPubKey(s), sig: btckeys.schnorrSign(s, am, fill(0x11)))
  check("pay", v["pay"], MsigInstruction(kind: ikExecute, proposal: p, approvals: approvals))
  echo "2. a 2-of-2 payment at nonce 1: the actors sorted as a map, the approvals re-signed here, every byte matches OK"
echo "3. LEZ's witnesses and ours verify over the values computed here OK"

# ── 4. a v0.4 account, as a v0.4.0-rc3 sequencer's getAccount answered (2026-11-20; v0.4.1's is the same shape) ───
import ../src/lez/account_view
block:
  let funded = parseJson("""{"nonce":0,"data":{"actor_states":{"11111111111111111111111111111111":[0,160,114,78,24,9,0,0,0,0,0,0,0,0,0,0]}}}""")
  let st = accountStateOf(funded)
  doAssert st.v4 and not st.v3 and st.balance == 10_000_000_000_000.u128 and st.shards.len == 1
  try:
    discard accountStateOf(newJNull())
    doAssert false, "a null answer is never read as an account here (exo-496)"
  except ValueError: discard
  # v0.4.1: a used public account also holds its current key state under the signature program
  let used = parseJson("""{"nonce":7,"data":{"actor_states":{"11111111111111111111111111111111":[224,69,217,77,24,9,0,0,0,0,0,0,0,0,0,0],"4bfm5whUyngutaHD2uj1kwa6PWtKK6U7URfwq3vHypry":[0,49,9,167,59,79,162,53,116,246,65,171,156,174,245,183,196,216,245,57,204,246,151,181,161,132,18,129,186,188,249,253,231]}}}""")
  let u = accountStateOf(used)
  doAssert u.v4 and u.nonce == 7.u128 and u.balance == 9_999_989_949_920.u128, $u.balance
  echo "4. a v0.4 account: its native balance from the actor states (v0.4.1's key state beside it); a bare null still raises OK"
