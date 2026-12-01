## How a rotation (D19, exo-3dc) reaches the prover, with no host and no chain: a stand-in prover
## records each request's mode and answers each job as told, and a private seam reads its state
## from a fixed note (src/settlement/settlement.nim, src/wallet/lez_msig_private.nim):
##   1. under a time lock, a rotation is queued as an ordinary instruction (exec), and only its
##      execution goes to the prover's rotate mode; without one, its Execute goes there at once;
##   2. a rotation whose fee sweep the zone included, though the Rotate then failed: the successor's
##      fee note is learned and sealed; one only sent, never seen included, is learned by nobody.
## (Which module method each mode reaches is msig_prover_fit_test's.)

import std/[json, tables, strutils, sequtils]
import ../src/lez/msig
import ../src/crypto/keystore
import ../src/wallet/[types, lez_multisig_live, lez_msig_chain, lez_msig_private, msig_prover]
import ../src/drivers/[driver, lez_msig]
import ../src/coordination/intent_events
import ../src/settlement/settlement
import ./probes/live_room

var fails = 0
template check(cond: bool, what: string) =
  if cond: echo "  ok   ", what
  else:
    echo "  FAIL ", what
    inc fails

proc hexToBytesOf(h: string): seq[byte] =
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))
proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)

type
  FakeProver = ref object of MsigProver
    modes: seq[string]
    answers: Table[string, JsonNode]
    n: int
  TestPriv = ref object of MsigPrivate
    st: MsigState

method submit(p: FakeProver, req: JsonNode): JsonNode =
  p.modes.add req{"mode"}.getStr()
  inc p.n
  %*{"job": $p.n}
method job(p: FakeProver, id: string): JsonNode = p.answers.getOrDefault(id, %*{"state": "proving"})
method forget(p: FakeProver, id: string) = discard
method readMsig(c: TestPriv, account: seq[byte]): MsigRead = MsigRead(found: true, state: c.st)
method nowMs(c: TestPriv): uint64 = 1_000_000_000'u64

let program = fill(0x11)
let ck = fill(0x22)
let label = msigLabel(ck)
let keys = @[Keystore(aliceKs), Keystore(bobKs)]
let config = MsigConfig(members: keys.mapIt(MsigMember(key: it.lezMemberKey(label), roles: RoleAll, weight: 1)),
                        threshold: 2, openExecution: true, actions: ActAll)
proc seam(p: FakeProver, timelockMs: uint64, createKey = ck): TestPriv =
  var cfg = config
  cfg.timelockMs = timelockMs
  TestPriv(rpc: newLezRpc("http://127.0.0.1:1"), rpcUrl: "http://127.0.0.1:1", ks: aliceKs, chain: "lez:local",
           program: program, payerLabel: "lez-member/0", prover: p, gms: fill(0x33), createKey: createKey,
           note: @[1'u8], noteN: 0, feeNote: @[2'u8], feeNoteN: 0, line: "v0.4",
           st: MsigState(version: 1, zone: fill(0x2e), createKey: createKey, epoch: 0, config: cfg,
                         consumed: newSeq[byte](32)))
let account = LezMsigAccount(chain: "lez:local", program: program, createKey: ck, zone: fill(0x2e), address: fill(0x44),
                             accountId: "lez:local:" & hexOf(fill(0x44)), config: config, private: true)
let p = MsigProposal(multisig: account.address, zone: account.zone, epoch: 0, nonce: 3,
                     action: MsigAction(kind: akRotate, successorKey: fill(0x55), successor: fill(0x66),
                                        changes: @[MsigChange(kind: ccRemoveMember, removed: config.members[1].key),
                                                   MsigChange(kind: ccSetThreshold, threshold: 1)]),
                     expiresMs: 9_000_000_000'u64, proposer: config.members[0].key)
var contributions: seq[SettleContribution]
for ks in keys:
  var h: array[32, byte]
  let m = approveMsg(proposalId(p))
  for i in 0 ..< 32: h[i] = m[i]
  contributions.add (contributor: "msig:" & hexOf(ks.lezMemberKey(label)),
                     bytes: contributionOf(ks.lezMemberKey(label), ks.lezMemberSign(label, h)))
let d = newLezMsigDriver(account)
d.successorCheck = proc(q: MsigProposal): string = ""      # the room's check is msig_rotation_test's
let effect = effectFromJson(lezMsigEffect(p))

echo "1. a time-locked rotation queues as exec, and executes as rotate"
block:
  let fp = FakeProver()
  let c = seam(fp, 120_000)
  c.successorFor = proc(k: seq[byte]): MsigPrivate = seam(FakeProver(), 0, k)
  let st = LezMsigSettlement(settlementFor(d, c, Account(chain: "lez:local", form: afPublic, id: "")))
  let a = st.assemble(d, effect, contributions)
  check(a.ok and parseJson(a.tx.payload)["msig"].getStr() == $ikQueue, "assembled: a Queue (" & a.error & a.detail & ")")
  check(not isRotationExecution(hexToBytesOf(parseJson(a.tx.payload)["op"].getStr())), "a Queue is not a rotation's execution")
  discard st.submit(a.tx, aliceKs)
  check(fp.modes == @["exec"], "the Queue went to exec, not rotate: " & $fp.modes)
  let eq = MsigInstruction(kind: ikExecuteQueued, proposal: p, atMs: 1_000_000_000'u64)
  check(isRotationExecution(borsh(eq)), "an ExecuteQueued of a Rotate is a rotation's execution")
  var tx = a.tx
  tx.payload = $(%*{"msig": $ikExecuteQueued, "op": hexOf(borsh(eq)), "proposal": proposalJson(p)})
  discard st.submit(tx, aliceKs)
  check(fp.modes == @["exec", "rotate"], "its ExecuteQueued went to rotate: " & $fp.modes)
block:
  let fp = FakeProver()
  let c = seam(fp, 0)
  c.successorFor = proc(k: seq[byte]): MsigPrivate = seam(FakeProver(), 0, k)
  let st = LezMsigSettlement(settlementFor(d, c, Account(chain: "lez:local", form: afPublic, id: "")))
  let a = st.assemble(d, effect, contributions)
  check(a.ok and parseJson(a.tx.payload)["msig"].getStr() == $ikExecute, "without a time lock: an Execute")
  discard st.submit(a.tx, aliceKs)
  check(fp.modes == @["rotate"], "which goes to rotate: " & $fp.modes)

echo "2. a failed rotation's fee sweep: learned only when the zone included it"
proc failedRotation(included: bool): tuple[old, next: TestPriv, sealed: seq[string]] =
  let fp = FakeProver()
  let c = seam(fp, 0)
  let nx = seam(FakeProver(), 0, fill(0x55))
  nx.feeNote = @[]
  nx.feeNoteN = -1
  var sealed: seq[string]
  nx.onFeeNote = proc(n: int, note: seq[byte], hash: string) = sealed.add "successor fee " & $n
  c.onFeeNote = proc(n: int, note: seq[byte], hash: string) = sealed.add "old fee " & $n
  let sent = c.sendRotate(borsh(MsigInstruction(kind: ikExecute, proposal: p)), nx)
  doAssert sent.ok, sent.error
  fp.answers[sent.hash[4 .. ^1]] = %*{"state": "failed", "error": "failed", "detail": "the rotation failed",
    "feeSweep": {"hash": "aa", "feePost": "0909", "oldFeePost": "0808", "swept": "5", "included": included}}
  check(c.included(sent.hash) and c.failure(sent.hash).len > 0, "the job reads as failed")
  (c, nx, sealed)
block:
  let (c, nx, sealed) = failedRotation(true)
  check(nx.feeNote == @[9'u8, 9] and c.feeNote == @[8'u8, 8], "included: both fee notes learned")
  check(sealed == @["successor fee 0", "old fee 1"], "and sealed: " & $sealed)
block:
  let (c, nx, sealed) = failedRotation(false)
  check(nx.feeNote.len == 0 and c.feeNote == @[2'u8], "only sent: neither learned, the old fee note kept")
  check(sealed.len == 0, "nothing sealed: " & $sealed)

if fails > 0:
  echo fails, " failed"
  quit(1)
echo "msig_rotation_seam_test: all passed"
