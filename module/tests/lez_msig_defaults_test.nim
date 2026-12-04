## lez-msig's defaults (exo-c0c, exo-a99, exo-5ed), with no chain:
##   1. private by default: an open that does not say private: false is private, and needs the
##      zone line's prover; without it the open is refused, naming the module to install, and
##      never made public. private: false opens a public one without asking the zone;
##   2. every time a client picks reaches a public validity window, so each is a whole minute:
##      an expiry rounds down (never longer than asked, still in the future), a Queue's at_ms
##      (the latest it may land) rounds up, so its ETA stays pessimistic, and ExecuteQueued's
##      (the earliest) is the minute it is sent in, at or after the ETA;
##   3. a proposal and a spend made in the room carry a whole-minute expiry;
##   4. settlement's Queue and ExecuteQueued carry whole-minute at_ms, in that order;
##   5. the live e2e's spend waits out a period too close to its end (exo-5ed);
##   6. a private Queue's at_ms leaves time for its proof (exo-30b): the proof commits to it, so
##      it is chosen before proving, from the proving budget, still a whole minute;
##   7. a private multisig's submit and final events name no transaction (exo-421c);
##   8. a private Execute, ExecuteQueued and Spend leave time to prove them before their window
##      closes (exo-30b).
## Needs the secp closure + libsodium.

import std/[json, options, sequtils, strutils]
import stint
import ../src/crypto/keystore
import ../src/drivers/driver
import ../src/drivers/lez_msig
import ../src/coordination/intent_events
import ../src/coordination/msig_room
import ../src/lez/msig
import ../src/bitcoin/tx                 # hexToBytes
import ../src/intents/materialization
import ../src/wallet/types
import ../src/wallet/msig_prover
import ../src/wallet/lez_msig_chain
import ../src/wallet/lez_msig_private
import ../src/settlement/settlement
import ./probes/msig_period

const Minute = 60_000'u64

# ── 1. private by default ─────────────────────────────────────────────────────
block:
  proc line(l: string): proc(): string = (proc(): string = l)
  let unreadable = proc(): string = raise newException(IOError, "connection refused")
  let none = proc(l: string): bool = false
  let both = proc(l: string): bool = true
  var p = msigPostureOf(%*{"threshold": 2}, line("v0.3"), both)
  doAssert p.ok and p.private, "no private key: private"
  p = msigPostureOf(%*{"threshold": 2}, line("v0.3"), none)
  doAssert not p.ok and p.error == "no-prover" and p.install == "lez_msig_module", $p
  doAssert "private: false" in p.detail, "it says how to open a public one: " & p.detail
  p = msigPostureOf(%*{"threshold": 2}, line("v0.4"), none)
  doAssert not p.ok and p.install == "lez_msig_v04_module", "v0.4 names its own prover"
  p = msigPostureOf(%*{"threshold": 2}, line("v0.4"), proc(l: string): bool = l == "v0.3")
  doAssert not p.ok and p.install == "lez_msig_v04_module", "the v0.3 prover does not serve a v0.4 zone"
  p = msigPostureOf(%*{"private": true}, line("v0.3"), none)
  doAssert not p.ok and p.error == "no-prover" and "private: false" notin p.detail,
    "asked for private: refused, with no offer of public"
  p = msigPostureOf(%*{"private": false}, unreadable, none)
  doAssert p.ok and not p.private, "private: false is public, and a zone that cannot be read does not block it"
  p = msigPostureOf(%*{}, unreadable, both)
  doAssert not p.ok and p.error == "refused" and "connection refused" in p.detail and "private: false" in p.detail
  p = msigPostureOf(%*{"private": "yes"}, line("v0.3"), both)
  doAssert not p.ok and p.error == "bad-spec"
  echo "1. private by default; no prover: refused, naming the module, never made public OK"

# ── 2. the times, to the minute ───────────────────────────────────────────────
block:
  for now in [1_790_000_000_000'u64, 1_790_000_000_001'u64, 1_790_000_059_999'u64, 1_790_000_040_000'u64]:
    for ttl in [Minute, Minute + 1, 24'u64 * 3_600_000, 7'u64 * 24 * 3_600_000]:
      let e = msigExpiryMs(now, ttl)
      doAssert e mod Minute == 0 and e > now and e <= now + ttl, "expiry " & $now & " + " & $ttl & " → " & $e
    let q = queueAtMs(now, 120_000)
    doAssert q mod Minute == 0 and q >= now + 120_000 and q < now + 120_000 + Minute, "Queue's at_ms"
    let x = executeQueuedAtMs(now)
    doAssert x mod Minute == 0 and x <= now and now - x < Minute, "ExecuteQueued's at_ms"
  var raised = false
  try: discard msigExpiryMs(1_790_000_000_000'u64, 59_999)
  except ValueError: raised = true
  doAssert raised, "an expiry under a minute away is refused"
  # ExecuteQueued is sent once the minute it is sent in is at or after the ETA
  let m0 = 1_790_000_040_000'u64                   # a whole minute
  doAssert m0 mod Minute == 0
  let eta = m0 + 90_000                            # 30 s into a minute
  doAssert not executeQueuedReady(eta, eta) and not executeQueuedReady(m0 + 119_999, eta)
  doAssert executeQueuedReady(m0 + 120_000, eta) and executeQueuedAtMs(m0 + 120_000) >= eta
  doAssert executeQueuedReady(m0 + 120_000, m0 + 120_000), "an ETA on the minute"
  echo "2. expiry down, Queue's at_ms up, ExecuteQueued's the minute it is sent in, after the ETA OK"

# ── the multisig, as the driver test builds it ────────────────────────────────
proc fill(x: byte): seq[byte] =
  result = newSeq[byte](32)
  for i in 0 ..< 32: result[i] = x

const Chain = "lez:local"
let program = fill(0x11)
let createKey = fill(0x22)
let zone = fill(0x2e)
proc keystore(seed: byte): Keystore =
  var a, b: array[32, byte]
  for i in 0 ..< 32: (a[i] = seed; b[i] = seed xor 0x5a)
  newInMemoryKeystore(a, b)
let ks = @[keystore(1), keystore(2), keystore(3)]
let label = msigLabel(createKey)
let keys = ks.mapIt(it.lezMemberKey(label))
let a = multisigPublic(program, createKey)
let lockMs = 90_000'u64                            # not a whole minute: the ETA is not one either
let config = MsigConfig(members: keys.mapIt(MsigMember(key: it, roles: RoleAll, weight: 1)), threshold: 2,
                        timelockMs: lockMs, openExecution: true, actions: ActAll,
                        limits: @[MsigLimit(id: 1, signers: @[keys[1]], threshold: 1, amount: 500.u128, periodMs: 3_600_000)])
let acct = LezMsigAccount(chain: Chain, program: program, createKey: createKey, zone: zone, address: a,
                          accountId: Chain & ":" & hexOf(a), epoch: 0, config: config)
let drv = newLezMsigDriver(acct)
var st = MsigState(version: 1, zone: zone, createKey: createKey, epoch: 0, config: config,
                   consumed: newSeq[byte](32))

# ── 3. a proposal and a spend from the room ───────────────────────────────────
let now0 = 1_790_000_037_123'u64
let pay = MsigAction(kind: akTransfer, to: fill(0x0e), amount: 100.u128)
let p = newMsigProposal(@[], ks[0], drv, st, pay, msigExpiryMs(now0, 7'u64 * 24 * 3_600_000))
doAssert p.expiresMs mod Minute == 0 and p.expiresMs > now0 and p.expiresMs <= now0 + 7'u64 * 24 * 3_600_000
doAssert newMsigProposal(@[], ks[0], drv, st, pay, now0 + 3_600_000).expiresMs mod Minute == 0,
  "the constructor rounds whatever it is handed"
let sp = newMsigSpend(@[], drv, st, 1, fill(0x0e), 100.u128, now0 + 86_400_000)
doAssert sp.expiresMs mod Minute == 0 and sp.expiresMs <= now0 + 86_400_000
echo "3. a proposal's and a spend's expiry are whole minutes OK"

# ── 4. settlement's Queue and ExecuteQueued ───────────────────────────────────
type FakeChain = ref object of MsigChain
  state: MsigState
  now: uint64
method readMsig(c: FakeChain, account: seq[byte]): MsigRead =
  MsigRead(found: account == a, state: c.state, balance: 5000.u128, height: 1)
method nowMs(c: FakeChain): uint64 = c.now

proc approval(i: int, p: MsigProposal): SettleContribution =
  var m: array[32, byte]
  let am = approveMsg(proposalId(p))
  for j in 0 ..< 32: m[j] = am[j]
  (contributor: ContributorPrefix & hexOf(keys[i]), bytes: contributionOf(keys[i], ks[i].lezMemberSign(label, m)))

block:
  let chain = FakeChain(chain: Chain, program: program, state: st, now: now0)
  let effect = effectFromJson(lezMsigEffect(p))
  let contributions = @[approval(0, p), approval(1, p)]
  let s = LezMsigSettlement(settlementFor(drv, chain, Account(chain: Chain, form: afPublic, id: "")))
  let q = s.assemble(drv, effect, contributions)
  doAssert q.ok, q.error & ": " & q.detail
  let qins = parseJson(q.tx.payload)
  doAssert qins["msig"].getStr() == $ikQueue
  let qi = decodeInstruction(hexToBytes(qins["op"].getStr()))
  doAssert qi.kind == ikQueue and qi.atMs mod Minute == 0, "Queue's at_ms is a whole minute: " & $qi.atMs
  doAssert qi.atMs >= now0 + 120_000, "and no earlier than now plus the slack: the ETA is pessimistic"
  # the program queues it with eta = at_ms + the lock (core rules.rs)
  let eta = qi.atMs + lockMs
  doAssert eta mod Minute != 0, "this lock makes an ETA off the minute"
  chain.state.queue = @[MsigQueued(nonce: p.nonce, proposalId: proposalId(p), etaMs: eta, expiresMs: p.expiresMs)]
  chain.now = eta + 1
  let early = s.assemble(drv, effect, contributions)
  doAssert not early.ok and "time lock ends" in early.detail, "past the ETA, but not a whole minute past it: " & early.detail
  chain.now = ceilMinute(eta) + 7_000
  let x = s.assemble(drv, effect, contributions)
  doAssert x.ok, x.detail
  let xi = decodeInstruction(hexToBytes(parseJson(x.tx.payload)["op"].getStr()))
  doAssert xi.kind == ikExecuteQueued and xi.atMs mod Minute == 0 and xi.atMs >= eta and xi.atMs <= chain.now,
    "ExecuteQueued's at_ms: a whole minute, at or after the ETA, no later than it is sent"
  doAssert xi.atMs < p.expiresMs
  # a lock that leaves no whole minute between the ETA and the expiry is refused before sending
  var tight = st
  tight.config.timelockMs = p.expiresMs - queueAtMs(now0, 120_000) - 1
  let s2 = LezMsigSettlement(settlementFor(drv, FakeChain(chain: Chain, program: program, state: tight, now: now0),
                                           Account(chain: Chain, form: afPublic, id: "")))
  let r2 = s2.assemble(drv, effect, contributions)
  doAssert not r2.ok and "time lock" in r2.detail, r2.detail
echo "4. settlement: Queue's at_ms rounds up, ExecuteQueued's is a whole minute after the ETA OK"

# ── 5. the e2e's spend waits out a period's end (exo-5ed) ─────────────────────
block:
  let hour = 3_600_000'u64
  let need = SpendMarginMs + 180_000
  doAssert spendWaitMs(10 * hour, hour, need) == 0, "a period just begun"
  doAssert spendWaitMs(10 * hour + hour - need, hour, need) == 0, "exactly enough left"
  let late = 10 * hour + hour - need + 1
  let w = spendWaitMs(late, hour, need)
  doAssert w > 0 and (late + w) div hour == 11 and hour - (late + w) mod hour >= need,
    "too close to the end: wait into the next period, with the step's time left"
  # the CI failure: settlement 30 s before the hour's end
  let ci = 10 * hour + hour - 30_000
  doAssert (ci + spendWaitMs(ci, hour, need)) div hour == 11
echo "5. the e2e's spend never starts within its step of a period's end OK"

# ── 6. a private Queue's slack covers its proof (exo-30b) ──────────────────────
# A private Queue is proved before it is sent, and the proof commits to its at_ms (the plan binds
# the window [—, at_ms] from the instruction, msig_core `claims`), so at_ms is chosen before
# proving: the slack is the proving budget, not the public two minutes.
type FakePriv = ref object of MsigPrivate
  state: MsigState
  now: uint64
method readMsig(c: FakePriv, account: seq[byte]): MsigRead =
  MsigRead(found: true, state: c.state, balance: 5000.u128, height: 1)
method nowMs(c: FakePriv): uint64 = c.now

block:
  # the budget: every measured v0.4 payment (BENCHMARKS.md, 64 cores) times the slowdown, plus
  # the margin, and at least the 3–5 minutes a proof takes there
  for (m, provedS) in [(1, 195.1), (3, 209.4), (5, 234.8), (10, 297.6)]:
    let b = proveBudgetMs(m)
    doAssert b >= uint64(provedS * 1000.0) * ProveSlowdown + ProveMarginMs, "M = " & $m & ": " & $b
    doAssert b > 5 * Minute
  doAssert proveBudgetMs(3) > proveBudgetMs(2), "more approvals take longer to prove"
  doAssert queueSlackFor(false, 32) == QueueSlackMs and QueueSlackMs == 120_000, "public: two minutes, whatever M"
  doAssert queueSlackFor(true, 2) == proveBudgetMs(2)

  let effect = effectFromJson(lezMsigEffect(p))
  let contributions = @[approval(0, p), approval(1, p)]
  proc queueOf(c: MsigChain): MsigInstruction =
    let s = LezMsigSettlement(settlementFor(drv, c, Account(chain: Chain, form: afPublic, id: "")))
    let q = s.assemble(drv, effect, contributions)
    doAssert q.ok, q.error & ": " & q.detail
    result = decodeInstruction(hexToBytes(parseJson(q.tx.payload)["op"].getStr()))
    doAssert result.kind == ikQueue
  let pub = queueOf(FakeChain(chain: Chain, program: program, state: st, now: now0))
  let priv = FakePriv(chain: Chain, program: program, state: st, now: now0, noteN: -1, feeNoteN: -1)
  let pq = queueOf(priv)
  doAssert pq.approvals.len == 2
  doAssert pub.atMs == ceilMinute(now0 + QueueSlackMs), "public: now plus two minutes, to the minute"
  doAssert pq.atMs == ceilMinute(now0 + proveBudgetMs(2)), "private: now plus the proving budget, to the minute"
  doAssert pq.atMs mod Minute == 0, "still a whole minute (#407)"
  doAssert pq.atMs >= now0 + proveBudgetMs(2), "a proof as slow as the budget still lands by at_ms"
  doAssert pq.atMs - now0 > 15 * Minute, "far past the 3–5 minutes a proof takes on 64 cores"
  # the ETA counts from at_ms, so it is later than the public one's, never earlier: pessimistic
  doAssert pq.atMs + lockMs > pub.atMs + lockMs
  # an explicit slack still wins (the e2e's dev-mode proofs take seconds)
  let fast = LezMsigSettlement(settlementFor(drv, priv, Account(chain: Chain, form: afPublic, id: "")))
  fast.queueSlackMs = 120_000
  let fq = fast.assemble(drv, effect, contributions)
  doAssert fq.ok and decodeInstruction(hexToBytes(parseJson(fq.tx.payload)["op"].getStr())).atMs == pub.atMs

  # #407's check, by posture: a lock that leaves a whole minute after the public Queue's at_ms
  # but not after the private one's is refused up front for the private multisig only
  var mid = st
  mid.config.timelockMs = p.expiresMs - ceilMinute(now0 + 10 * Minute) - Minute
  doAssert ceilMinute(ceilMinute(now0 + QueueSlackMs) + mid.config.timelockMs) < p.expiresMs
  let s3 = LezMsigSettlement(settlementFor(drv, FakeChain(chain: Chain, program: program, state: mid, now: now0),
                                           Account(chain: Chain, form: afPublic, id: "")))
  doAssert s3.assemble(drv, effect, contributions).ok, "public: the lock fits"
  let s4 = LezMsigSettlement(settlementFor(drv, FakePriv(chain: Chain, program: program, state: mid, now: now0,
                                                         noteN: -1, feeNoteN: -1),
                                           Account(chain: Chain, form: afPublic, id: "")))
  let r4 = s4.assemble(drv, effect, contributions)
  doAssert not r4.ok and "time lock" in r4.detail and "once proved" in r4.detail, r4.detail
  # a lock that leaves the Queue's slack and a whole minute, but not the time to prove the
  # ExecuteQueued before the expiry, is refused for the private multisig (its ExecuteQueued is
  # proved too, from the minute the lock ends) and queued for the public one
  var tight = st
  tight.config.timelockMs = p.expiresMs - ceilMinute(now0 + proveBudgetMs(2)) - 2 * Minute
  let s6 = LezMsigSettlement(settlementFor(drv, FakePriv(chain: Chain, program: program, state: tight, now: now0,
                                                         noteN: -1, feeNoteN: -1),
                                           Account(chain: Chain, form: afPublic, id: "")))
  let r6 = s6.assemble(drv, effect, contributions)
  doAssert not r6.ok and "to prove its execution" in r6.detail, r6.detail
  let s7 = LezMsigSettlement(settlementFor(drv, FakeChain(chain: Chain, program: program, state: tight, now: now0),
                                           Account(chain: Chain, form: afPublic, id: "")))
  doAssert s7.assemble(drv, effect, contributions).ok, "public: the same lock is queued"
  # and one that leaves the ExecuteQueued's proving budget after the lock ends is queued
  var roomy = st
  roomy.config.timelockMs = p.expiresMs - ceilMinute(now0 + proveBudgetMs(2)) - proveBudgetMs(1) - Minute
  let s5 = LezMsigSettlement(settlementFor(drv, FakePriv(chain: Chain, program: program, state: roomy, now: now0,
                                                         noteN: -1, feeNoteN: -1),
                                           Account(chain: Chain, form: afPublic, id: "")))
  let r5 = s5.assemble(drv, effect, contributions)
  doAssert r5.ok, r5.detail
  let i5 = decodeInstruction(hexToBytes(parseJson(r5.tx.payload)["op"].getStr()))
  doAssert ceilMinute(i5.atMs + roomy.config.timelockMs) < p.expiresMs
  doAssert p.expiresMs - ceilMinute(i5.atMs + roomy.config.timelockMs) >= proveBudgetMs(1)

  # a v0.4 multisig (it has a deposits' cursor) may collect up to four deposits in the same proof
  let v04 = FakePriv(chain: Chain, program: program, state: st, now: now0, noteN: -1, feeNoteN: -1,
                     inboundCursor: "17")
  doAssert queueOf(v04).atMs == ceilMinute(now0 + proveBudgetMs(2, MaxCollect))
  doAssert proveBudgetMs(2, MaxCollect) == proveBudgetMs(2) + ProveSlowdown * ProvePerDepositMs * uint64(MaxCollect)

  # ExecuteQueued is unchanged: its at_ms is the EARLIEST it may land, so a slow proof only lands
  # it later, inside [at_ms, expires)
  priv.state.queue = @[MsigQueued(nonce: p.nonce, proposalId: proposalId(p), etaMs: pq.atMs + lockMs, expiresMs: p.expiresMs)]
  priv.now = ceilMinute(pq.atMs + lockMs) + 5_000
  let sx = LezMsigSettlement(settlementFor(drv, priv, Account(chain: Chain, form: afPublic, id: "")))
  let x = sx.assemble(drv, effect, contributions)
  doAssert x.ok, x.detail
  let xi = decodeInstruction(hexToBytes(parseJson(x.tx.payload)["op"].getStr()))
  doAssert xi.kind == ikExecuteQueued and xi.atMs == executeQueuedAtMs(priv.now) and xi.atMs >= pq.atMs + lockMs
echo "6. a private Queue's at_ms leaves its proof time, and its lock leaves the ExecuteQueued's (a whole minute, pessimistic, refused up front when either no longer fits) OK"

# ── 7. what the room's submit and final events name (exo-421c) ─────────────────
block:
  let tx = "ab".repeat(32)
  let pub = LezMsigSettlement(settlementFor(drv, FakeChain(chain: Chain, program: program, state: st, now: now0),
                                            Account(chain: Chain, form: afPublic, id: "")))
  doAssert pub.roomRefOf(TxRef(chain: Chain, id: tx)) == tx, "public: the hash, which the chain names anyway"
  let priv = LezMsigSettlement(settlementFor(drv, FakePriv(chain: Chain, program: program, state: st, now: now0,
                                                           noteN: -1, feeNoteN: -1),
                                             Account(chain: Chain, form: afPublic, id: "")))
  doAssert priv.roomRefOf(TxRef(chain: Chain, id: "job:7")) == "", "private: nothing, not even the prover's job"
  doAssert priv.roomRefOf(TxRef(chain: Chain, id: tx)) == ""
  doAssert submitEvent("0x01", chainRef = priv.roomRefOf(TxRef(chain: Chain, id: tx))).value == "1"
  doAssert finalEvent("0x01", chainRef = priv.roomRefOf(TxRef(chain: Chain, id: tx))).value == "1"
echo "7. a private multisig's room events name no transaction; a public one's name its hash OK"

# ── 8. a private Execute and a private Spend leave time to prove them (exo-30b) ──
block:
  # Execute (no time lock): it must land before the proposal expires, and is proved first
  var open = st
  open.config.timelockMs = 0
  let effect = effectFromJson(lezMsigEffect(p))
  let contributions = @[approval(0, p), approval(1, p)]
  proc exec(c: MsigChain): Assembled =
    LezMsigSettlement(settlementFor(drv, c, Account(chain: Chain, form: afPublic, id: ""))).assemble(drv, effect, contributions)
  let late = p.expiresMs - proveBudgetMs(2) + Minute
  let r1 = exec(FakePriv(chain: Chain, program: program, state: open, now: late, noteN: -1, feeNoteN: -1))
  doAssert not r1.ok and "sooner than proving it may take" in r1.detail, r1.detail
  doAssert exec(FakeChain(chain: Chain, program: program, state: open, now: late)).ok, "public: sent at once, no proof"
  let r2 = exec(FakePriv(chain: Chain, program: program, state: open, now: p.expiresMs - proveBudgetMs(2) - Minute,
                         noteN: -1, feeNoteN: -1))
  doAssert r2.ok and parseJson(r2.tx.payload)["msig"].getStr() == $ikExecute, r2.detail
  # a rotation's execution proves the fee sweep first: its budget is larger
  doAssert ProveSlowdown * ProveSweepMs > 0

  # a queued action's ExecuteQueued, sent by hand: refused once proving it may outlast the expiry
  var q = st
  q.queue = @[MsigQueued(nonce: p.nonce, proposalId: proposalId(p), etaMs: now0, expiresMs: p.expiresMs)]
  let r3 = exec(FakePriv(chain: Chain, program: program, state: q, now: p.expiresMs - proveBudgetMs(1) + Minute,
                         noteN: -1, feeNoteN: -1))
  doAssert not r3.ok and "proving its execution" in r3.detail, r3.detail
  let r4 = exec(FakePriv(chain: Chain, program: program, state: q, now: p.expiresMs - proveBudgetMs(1) - Minute,
                         noteN: -1, feeNoteN: -1))
  doAssert r4.ok and parseJson(r4.tx.payload)["msig"].getStr() == $ikExecuteQueued, r4.detail

  # Spend: it must land inside its period (and before its expiry), and a private one is proved first
  let hour = 3_600_000'u64
  proc spendSig(i: int, s: MsigSpend): SettleContribution =
    var m: array[32, byte]
    let sm = spendMsg(s)
    for j in 0 ..< 32: m[j] = sm[j]
    (contributor: ContributorPrefix & hexOf(keys[i]), bytes: contributionOf(keys[i], ks[i].lezMemberSign(label, m)))
  proc spend(d: LezMsigDriver, c: MsigChain, s: MsigSpend): Assembled =
    LezMsigSettlement(settlementFor(d, c, Account(chain: Chain, form: afPublic, id: ""))).assemble(
      d, effectFromJson(lezMsigSpendEffect(s)), @[spendSig(1, s)])
  let periodEnd = (now0 div hour + 1) * hour
  let b1 = proveBudgetMs(1)
  doAssert b1 > SpendMarginMs and b1 < hour - 10 * Minute
  let tooLate = periodEnd - b1 + Minute     # more than the public two minutes left, less than the budget
  let rs = spend(drv, FakePriv(chain: Chain, program: program, state: st, now: tooLate, noteN: -1, feeNoteN: -1), sp)
  doAssert not rs.ok and "sooner than proving may take" in rs.detail, rs.detail
  doAssert spend(drv, FakeChain(chain: Chain, program: program, state: st, now: tooLate), sp).ok,
    "public: two minutes before the period ends is enough"
  let inTime = periodEnd - b1 - Minute
  doAssert inTime div hour == now0 div hour
  let ok = spend(drv, FakePriv(chain: Chain, program: program, state: st, now: inTime, noteN: -1, feeNoteN: -1), sp)
  doAssert ok.ok and parseJson(ok.tx.payload)["msig"].getStr() == $ikSpend, ok.detail
  # a limit whose period is shorter than proving can take is never spendable privately
  var short = config
  short.limits = @[MsigLimit(id: 2, signers: @[keys[1]], threshold: 1, amount: 500.u128, periodMs: 10 * Minute)]
  var acct2 = acct
  acct2.config = short
  let drv2 = newLezMsigDriver(acct2)
  var st2 = st
  st2.config = short
  let sp2 = newMsigSpend(@[], drv2, st2, 2, fill(0x0e), 100.u128, now0 + 86_400_000)
  let rshort = spend(drv2, FakePriv(chain: Chain, program: program, state: st2, now: now0 - now0 mod (10 * Minute),
                                    noteN: -1, feeNoteN: -1), sp2)
  doAssert not rshort.ok and "shorter than proving" in rshort.detail, rshort.detail
  doAssert spend(drv2, FakeChain(chain: Chain, program: program, state: st2, now: now0 - now0 mod (10 * Minute)), sp2).ok,
    "public: the same limit spends"
echo "8. a private Execute, ExecuteQueued and Spend are refused up front when proving them may outlast their window OK"

echo "lez_msig_defaults_test: all passed"
