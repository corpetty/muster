## A PRIVATE lez-msig from a muster room, through the prover, against the real program on a
## LEZ v0.3 zone (exo-efa, docs/design/lez-msig.md §6).
##
##   infra/lez/localnet.sh                              # a dev-mode zone (RISC0_DEV_MODE=1)
##   (cd programs/lez-msig && cargo build --release -p msig_host --bin msig_exec)
##   MUSTER_LEZ_MSIG_PROGRAM=<the deployed program> module/tests/run-suite.sh e2e lez_msig_private
##
## The prover here is `msig_exec`, the lez_msig_module's own code as a CLI (CliMsigProver); the
## module calls the same function. In order:
##   1. the ceremony, private: Alice opens a 2-of-3 and seals a fresh group secret to each
##      member; each member opens the same secret, and no one else in the room can;
##   2. Alice creates it through the prover (one privacy-preserving transaction, signed by
##      nobody); once the chain includes it, her client seals the note into the room, and Bob
##      and Carol read the multisig's state from it; Alice discloses the account, private;
##   3. Alice deposits into the vault from her own public account: the prover proves it, her
##      keystore signs it, the prover sends it; the new note reaches everyone;
##   4. Bob proposes a payment, Carol approves, Carol's client settles: the prover proves the
##      program's execution over the note, the recipient is paid, and every member reads the
##      new balance from the note Carol sealed;
##   5. the chain's copy of that transaction names no member key and no approval;
##   6. a payment the vault cannot cover is refused while proving: nothing is sent;
##   7. below threshold, nothing reaches the prover;
##   8. a lost note: Carol settles a payment but her note never reaches the room. Alice reads the
##      stale note, recovers the newest from the chain with the group's viewing key, and seals it
##      into the room; Bob reads it there;
##   9. the recovered note is spendable: a further payment settles from it.
##
## On LEZ v0.4.1, the one v0.4 guest (it can rotate, D19, §13):
##   MUSTER_LEZ_VERSION=v0.4.1 infra/lez/localnet.sh
##   MUSTER_LEZ_VERSION=v0.4.1 infra/lez/localnet.sh deploy programs/lez-msig/lez04/artifacts/msig.bin
##   (cd programs/lez-msig/lez04 && CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS=true cargo build --release -p msig_host04 --bin msig_exec04)
##   MUSTER_LEZ_VERSION=v0.4.1 TEST_TIMEOUT=5400 MUSTER_LEZ_MSIG_PROGRAM=<its hex> \
##     TEST_ARGS=http://127.0.0.1:3040 module/tests/run-suite.sh e2e lez_msig_private
##
## On LEZ v0.4 (exo-05f; MUSTER_LEZ_VERSION=v0.4.1, the prover lez04's msig_exec04) every
## transaction pays its fee inside its proof from the group's fee account (D17): before Create,
## Alice tops it up from her own public account, and each transaction's new fee note is sealed
## into the room beside the multisig's. The payee is an account with a key, since v0.4 admits a
## fresh public account only by its key (on v0.4.1 its initial key state, keys04.nim). Also on v0.4: 10. a private payee; 11. a deposit from outside
## the group; 12. a Call from the room (exo-0db), after every member reads the fee account's balance
## against the next transaction's reserve (exo-8ef) and, when it cannot pay it, Alice tops it up.
## 13. removing a member rotates the multisig (D19, exo-3dc), on the same program (its one guest
## rotates, D20), in a fresh room: Alice proposes removing Carol, the new group secret sealed to Alice and Bob only;
## Bob re-derives the successor and approves; Bob settles: the fee account swept, then ONE transaction
## retires the vault and moves it, 5000, to the successor; Carol opens nothing of it and the room
## re-keys her out; the remaining two pay from the successor; an outsider's late deposit to the
## retired address is swept forward. (A program whose image the prover does not embed cannot be
## proved for at all, wrong-program; msig_prover_fit_test and lez04's tests hold that path.)
## 14. on the successor, a time lock: a 2-of-2 removes Bob, who approves his own removal; the threshold
## falls to 1 of 1; the rotation is queued as an ordinary instruction and executed, after the lock, as
## a rotation; the second successor holds everything.
## 15. adding a member (exo-7bb): Bob, out since 14 but still in the room, shares a LEZ account; Alice adds it
## with a threshold of 2 through the private 1-of-1; her client seals him the secret and notes; a payment needs both.

import std/[os, json, strutils, sequtils, times, options, httpclient]
import stint
import ../src/log/log
import ../src/drivers/driver
import ../src/drivers/profile
import ../src/drivers/kinds
import ../src/drivers/lez_msig
import ../src/lez/msig
import ../src/lez/tx as leztx       # publicAccountId
import ../src/lez/keys04            # v0.4.1's public accounts
import ../src/bitcoin/tx                 # toHex / hexToBytes
import ../src/crypto/keystore
import ../src/wallet/types
import ../src/wallet/lez_multisig_live   # LezRpc
import ../src/wallet/lez_msig_chain
import ../src/wallet/lez_msig_private
import ../src/wallet/msig_prover
import ../src/settlement/settlement
import ../src/coordination/[session, intent_events, intents, live, accounts, authorship, msig_room, msig_members,
                            msig_rotation, member_accounts]
import ../src/lez/msig_gas                # feeAccountStatus
import ./probes/live_room
import ./probes/lez_funding

let url = (if paramCount() >= 1: paramStr(1) else: "http://127.0.0.1:3040")
const Chain = "lez:local"
const PayerLabel = "lez-member/0"
const ProposalTtlMs = 4'u64 * 3_600_000
  ## settlement refuses a private action closer to its expiry than proving it may take: the budget
  ## is pessimistic (a laptop, four deposits collected, a rotation's fee sweep; up to about 50 min,
  ## settlement.proveBudgetMs), so a proposal here expires in four hours (exo-30b)
let v04 = getEnv("MUSTER_LEZ_VERSION").startsWith("v0.4")
let exe = getEnv("MUSTER_MSIG_EXEC", currentSourcePath.parentDir.parentDir.parentDir /
                 (if v04: "programs/lez-msig/lez04/target/release/msig_exec04" else: "programs/lez-msig/target/release/msig_exec"))
doAssert fileExists(exe), "build the prover CLI first: cargo build --release -p " &
  (if v04: "msig_host04 --bin msig_exec04 (in lez04)" else: "msig_host --bin msig_exec") & " (" & exe & ")"
let programText = getEnv("MUSTER_LEZ_MSIG_PROGRAM")
doAssert programText.len == 64, "name the deployed program: MUSTER_LEZ_MSIG_PROGRAM"
let program = hexToBytes(programText)
let prover = newCliMsigProver(exe, @[("RISC0_DEV_MODE", getEnv("RISC0_DEV_MODE", "1"))])

let rpc = newLezRpc(url)
var r = newRoom3("/muster/1/lez-msig-private-e2e/" & $epochTime().int & "/proto")
let kss = @[Keystore(aliceKs), Keystore(bobKs), Keystore(room3CarolKs)]
let sessions = @[r.alice, r.bob, r.carol]
proc pollAll() =
  for s in sessions: s.poll()
proc waitFor(what: string, cond: proc(): bool, seconds = 300) =
  let until = epochTime() + float(seconds)
  while not cond():
    doAssert epochTime() < until, "timed out waiting for " & what
    sleep(2000)

proc outsiderPays(ks: Keystore, payer, to: seq[byte], amount: UInt128): string =
  ## A public payment of `amount` from `payer` (the PayerLabel account of `ks`) to `to`, as any
  ## outsider makes it (LEZ v0.4.1): the payer's native balance, declared Signer; its witness
  ## entry at its nonce, signed over the message bound to the zone and its next key.
  let nonce = rpc.getAccount04(payer).nonce
  var m = LezMessage4(root: nativeActor(payer, signer = true),
                      message: nativeTransfer04(to, amount),
                      actors: @[nativeActor(payer, signer = true)],
                      nonces: @[(account: payer, nonce: nonce)],
                      fee: some LezFee(payer: payer, gasLimit: 200_000, tip: 0,
                                       maxFee: (202_000'u64 * rpc.feeCeiling() * 2).stuint(128)))
  let next = ks.lezMemberKeyState04(PayerLabel, nonce + 1.u128)
  let h = messageWithKeys(m, rpc.getZoneId(), @[next])
  rpc.sendTransaction(leeTxPublic(m, @[LezWitness4(authData: ks.lezMemberAuth04(PayerLabel, nonce, h), next: next)]))

# ── 1. the ceremony, private ───────────────────────────────────────────────────
let zone = tagged("muster-msig/v1/zone", cast[seq[byte]]("lez:local"))
let members = kss.mapIt((id: memberId(it), roles: RoleAll, weight: 1'u16))
let ck = msigOpen(r.alice, aliceKs, Chain, program, zone, members, 2, 0, true, private = true)
pollAll()
r.alice.msigJoin(aliceKs, ck)
pollAll()
doAssert joinInvited(r.bob, bobKs) == 1 and joinInvited(r.carol, room3CarolKs) == 1
pollAll()
let cer = ceremonyOf(r.alice.roomEvents(), r.topic, ck).get
doAssert cer.ready and cer.private
let gms = groupSecretOf(r.alice.roomEvents(), aliceKs, r.topic, ck)
doAssert gms.isSome
for i in 1 .. 2:
  doAssert groupSecretOf(sessions[i].roomEvents(), kss[i], r.topic, ck) == gms, "every member opens the same secret"
var s71, s72: array[32, byte]
for j in 0 ..< 32: (s71[j] = 0x71; s72[j] = 0x72)
let outsider = newInMemoryKeystore(s71, s72)
doAssert groupSecretOf(r.alice.roomEvents(), outsider, r.topic, ck).isNone, "no one else opens it"
let config = configOf(cer)
echo "1. the ceremony, private: one group secret, sealed to each member and opened by each OK"

# every member's chain seam: their own keystore, the shared secret, the note the room carries
let createKey = hexToBytes(ck)
proc chainFor(i: int): MsigPrivate =
  result = newMsigPrivate(rpc, url, kss[i], Chain, program, PayerLabel, prover, gms.get, createKey)
  let s = sessions[i]
  let ks = kss[i]
  let c = result
  result.onNote = proc(n: int, note: seq[byte], hash: string) =
    s.publishNote(ks, cer, n, note, hash, cursor = c.inboundCursor)
  result.onFeeNote = proc(n: int, note: seq[byte], hash: string) =
    s.publishNote(ks, cer, n, note, hash, kind = "feenote")
proc refresh(c: MsigPrivate, i: int) =
  pollAll()
  let ln = latestNote(sessions[i].roomEvents(), kss[i], r.topic, ck)
  if ln.found: c.learn(ln.n, ln.note, ln.cursor)
  let fn = latestNote(sessions[i].roomEvents(), kss[i], r.topic, ck, kind = "feenote")
  if fn.found: c.learnFee(fn.n, fn.note)
let chains = @[chainFor(0), chainFor(1), chainFor(2)]

# ── 2. create through the prover; the note into the room; disclose ──────────
let a = chains[0].derive()
doAssert chains[1].derive() == a, "every member derives the same private PDA"
doAssert a != multisigPublic(program, createKey), "not the public posture's address"
fundFrom(url, chains[0].payer(), e2eFund(),
         (if v04: kss[0].lezMemberKeyState04(PayerLabel, 0.u128) else: kss[0].lezMemberKey(PayerLabel)))
waitFor("Alice's account funded", proc(): bool = rpc.getAccount04(chains[0].payer()).balance > 0.u128)
if v04:
  # the group's fee account, topped up from Alice's own account; it pays its own first fee
  let sent = chains[0].topUp(50_000_000.u128)
  doAssert sent.ok, sent.error
  waitFor("the top-up included", proc(): bool = chains[0].included(sent.hash))
  doAssert chains[0].failure(sent.hash) == "", chains[0].failure(sent.hash)
  for i in 0 .. 2: chains[i].refresh(i)
  doAssert chains[2].feeNote.len > 0, "Carol reads the fee account's note from the room"
  echo "   v0.4: Alice topped up the group's fee account; its note sealed to every member"
block:
  let sent = chains[0].sendOp(borsh(MsigInstruction(kind: ikCreate, zone: zone, config: config)))
  doAssert sent.ok, sent.error
  waitFor("the Create included", proc(): bool = chains[0].included(sent.hash))
  doAssert chains[0].failure(sent.hash) == "", chains[0].failure(sent.hash)
for i in 0 .. 2: chains[i].refresh(i)
for i in 0 .. 2:
  let rd = chains[i].readMsig(a)
  doAssert rd.found and rd.state.config == config and rd.state.epoch == 0, "member " & $i & " reads the note"
doAssert (if v04: rpc.getAccount04(a) else: rpc.getAccount(a)).shards.len == 0, "the chain holds nothing in the clear at the PDA"
let acct = LezMsigAccount(chain: Chain, program: program, createKey: createKey, zone: zone, address: a,
                          accountId: Chain & ":" & hexOf(a), epoch: 0, config: config, private: true)
let ra = RoomAccount(family: LezMsigFamily, chain: Chain, address: hexOf(a), label: "private treasury",
                     signers: config.members.mapIt(hexOf(it.key)), threshold: 2, config: configJsonOf(acct))
r.alice.publishAuthored(aliceKs, accountDiscloseEvent(ra, memberId(aliceKs)))
pollAll()
let policy = "lez-msig@" & acct.accountId
let roomDriverFor: DriverFor = proc(kind: string): Driver =
  driverForPolicy(kind, reduceAccounts(r.alice.roomEvents()), proc(k: string): Driver = newUnsupportedDriver(k))
doAssert roomDriverFor(policy) of LezMsigDriver, "the room resolves the disclosed account"
let drv = LezMsigDriver(roomDriverFor(policy))
doAssert drv.account.private and drv.profile.family == LezMsigPrivateFamily
doAssert lezMsigDisclosureCheck(reduceAccounts(r.alice.roomEvents())[0]).status == acUnknown,
  "the room alone cannot check a private address; a member's prover derives it (above)"
echo "2. created through the prover, the note sealed into the room and read by all three; disclosed, private OK"

# ── 3. a deposit, signed in the keystore ──────────────────────────────────────
block:
  let sent = chains[0].fund(5000.u128)
  doAssert sent.ok, sent.error
  waitFor("the deposit included", proc(): bool = chains[0].included(sent.hash))
  doAssert chains[0].failure(sent.hash) == "", chains[0].failure(sent.hash)
for i in 0 .. 2: chains[i].refresh(i)
doAssert chains[2].readMsig(a).balance == 5000.u128, "Carol reads the deposit from the note"
echo "3. Alice deposited 5000 from her own account, signed in her keystore; every member reads it OK"

# ── 4. propose, approve, settle ───────────────────────────────────────────────
let recipientKey = kss[0].lezMemberKeyState04("lez-msig-e2e/recipient", 0.u128)   # its initial key (v0.4.1)
let recipient = (if v04: accountIdOfKeyState04(recipientKey) else: hexToBytes("0d".repeat(32)))
if v04:
  fundFrom(url, recipient, "1", recipientKey)
  waitFor("the payee exists", proc(): bool = rpc.getAccount04(recipient).balance > 0.u128)
let before = rpc.getAccount(recipient).balance
var seqNo = 100'u64
proc propose(i: int, action: MsigAction, payee: seq[byte] = @[]): string =
  inc seqNo
  chains[i].refresh(i)
  let p = newMsigProposal(sessions[i].roomEvents(), kss[i], drv, chains[i].readMsig(a).state, action,
                          uint64(epochTime() * 1000) + ProposalTtlMs)
  let (id, approval) = liveMsigPropose(sessions[i], kss[i], roomDriverFor, policy, drv, p, int64(epochTime()), seqNo, bindCtx(),
                                       payee)
  doAssert approval.len > 0 and not approval.startsWith("refused"), "the proposer's own approval: " & approval
  pollAll()
  id
proc approve(i: int, id: string) =
  let res = liveContribute(sessions[i], kss[i], roomDriverFor, id, "", "", bindCtx(), uint64(epochTime()))
  doAssert not res.startsWith("refused") and not res.startsWith("unknown"), "approve " & $i & ": " & res
  pollAll()
proc contributionsOf(id: string): seq[SettleContribution] =
  for e in r.alice.roomEvents():
    let p = e.key.split('/')
    if p.len >= 4 and p[0] == "intent" and p[1] == id and p[2] == "sig":
      result.add (contributor: p[3], bytes: hexToBytes(e.value))
proc settleBy(i: int, id: string): tuple[st: LezMsigSettlement, asm0: Assembled] =
  chains[i].refresh(i)
  let st = LezMsigSettlement(settlementFor(drv, chains[i], Account(chain: Chain, form: afPublic, id: "")))
  (st, st.assemble(drv, effectFromJson(effectJsonOf(r.alice.roomEvents(), id)), contributionsOf(id)))
proc settleAndWatch(i: int, id: string): tuple[f: Finality, txRef: TxRef] =
  let (st, asm0) = settleBy(i, id)
  doAssert asm0.ok, asm0.error & ": " & asm0.detail
  result.txRef = st.submit(asm0.tx, kss[i])
  let until = epochTime() + 300
  while true:
    result.f = st.watch(result.txRef)
    if result.f.status == fsFinal:
      # the room records the transaction's hash, never the prover's job id
      doAssert st.chainRefOf(result.txRef).len == 64 and st.chainRefOf(result.txRef) == chains[i].txHashOf(result.txRef.id),
        "chainRefOf: " & st.chainRefOf(result.txRef)
    if result.f.status != fsPending or epochTime() > until: return
    sleep(2000)

let pay = propose(1, MsigAction(kind: akTransfer, to: recipient, amount: 1200.u128))
approve(2, pay)
doAssert intentState(r.alice.roomEvents(), roomDriverFor, pay) == "executable", "2 of 3"
let (f, payRef) = settleAndWatch(2, pay)
doAssert f.status == fsFinal, $f
doAssert payRef.id.startsWith("job:")
doAssert chains[2].txHashOf(payRef.id).len == 64, "the room records the transaction's hash, never the job"
waitFor("the payee credited " & "1200", proc(): bool = rpc.getAccount(recipient).balance == before + 1200.u128, 60)   # a deferred public effect
for i in 0 .. 2: chains[i].refresh(i)
doAssert chains[0].readMsig(a).balance == 3800.u128 and not chains[0].readMsig(a).state.nonceFree(0),
  "Alice reads the payment from the note Carol sealed"
echo "4. Bob proposed, Carol approved and settled: proved over the note, the recipient paid, every member reads 3800 OK"

# ── 5. what the chain shows ───────────────────────────────────────────────────
block:
  let txHash = chains[2].txHashOf(payRef.id)
  doAssert txHash.len == 64
  let c = newHttpClient()
  defer: c.close()
  c.headers = newHttpHeaders({"Content-Type": "application/json"})
  let body = c.postContent(url, $(%*{"jsonrpc": "2.0", "id": 1, "method": "getTransaction", "params": [txHash]})).toLowerAscii()
  doAssert body.len > 200, "the transaction is on chain"
  for m in config.members: doAssert hexOf(m.key) notin body, "a member's approval key is on chain"
  doAssert hexOf(createKey) notin body, "the create key is on chain"
echo "5. the chain's copy of the payment names no member key, no approval and no create key OK"

# ── 6. refused while proving ──────────────────────────────────────────────────
let tooMuch = propose(0, MsigAction(kind: akTransfer, to: recipient, amount: 1_000_000.u128))
approve(1, tooMuch)
let (f6, _) = settleAndWatch(0, tooMuch)
doAssert f6.status == fsFailed and "while proving" in f6.detail, $f6
waitFor("the payee credited " & "1200", proc(): bool = rpc.getAccount(recipient).balance == before + 1200.u128, 60)   # a deferred public effect
echo "6. more than the vault holds: refused while proving, nothing sent (", f6.detail[0 ..< min(70, f6.detail.len)], "…) OK"

# ── 7. below threshold ────────────────────────────────────────────────────────
let lone = propose(0, MsigAction(kind: akTransfer, to: recipient, amount: 7.u128))
let (_, loneAsm) = settleBy(0, lone)
doAssert not loneAsm.ok and loneAsm.error == "insufficient-signatures", loneAsm.error
echo "7. one approval of two: nothing reaches the prover (", loneAsm.detail, ") OK"

# ── 8. a lost note, recovered from the chain ───────────────────────────────────
let lost = propose(1, MsigAction(kind: akTransfer, to: recipient, amount: 300.u128))
approve(0, lost)
let (carolOnNote, carolOnFeeNote) = (chains[2].onNote, chains[2].onFeeNote)
chains[2].onNote = nil                                    # Carol goes away before sealing her notes
chains[2].onFeeNote = nil
let (f8, _) = settleAndWatch(2, lost)
doAssert f8.status == fsFinal, $f8
chains[2].onNote = carolOnNote
chains[2].onFeeNote = carolOnFeeNote
waitFor("the payee credited " & "1500", proc(): bool = rpc.getAccount(recipient).balance == before + 1500.u128, 60)   # a deferred public effect
chains[0].refresh(0)
doAssert chains[0].readMsig(a).balance == 3800.u128, "Alice's room still carries the old note: " & $chains[0].readMsig(a).balance
block:
  let sent = chains[0].recover()
  doAssert sent.ok, sent.error
  waitFor("the scan", proc(): bool = chains[0].included(sent.hash))
  doAssert chains[0].failure(sent.hash) == "", chains[0].failure(sent.hash)
doAssert chains[0].readMsig(a).balance == 3500.u128, "the chain's newest note: 3500"
chains[1].refresh(1)
doAssert chains[1].readMsig(a).balance == 3500.u128, "Bob reads the recovered note in the room"
echo "8. a note that never reached the room: recovered from the chain by the group's viewing key, sealed in OK"

# ── 9. the recovered note is spendable ───────────────────────────────────────
let after = propose(0, MsigAction(kind: akTransfer, to: recipient, amount: 100.u128))
approve(1, after)
let (f9, _) = settleAndWatch(1, after)
doAssert f9.status == fsFinal, $f9
waitFor("the payee credited " & "1600", proc(): bool = rpc.getAccount(recipient).balance == before + 1600.u128, 60)   # a deferred public effect
echo "9. a payment settles from the recovered note OK"

# ── 10. a private payee (LEZ v0.4, exo-ea3) ──────────────────────────────────
if v04:
  # the recipient a payee shares (fixed keys, from LEZ's own crates: tests/vectors/lez-msig/v04-recipients.json)
  let vec = parseJson(readFile(currentSourcePath.parentDir / "vectors" / "lez-msig" / "v04-recipients.json"))
  let rec = hexToBytes(vec["recipients"][1]["recipient"].getStr())
  let paidTo = recipientAddress(decodeRecipient(rec))
  let priv = propose(1, MsigAction(kind: akTransfer, to: paidTo, amount: 1000.u128), rec)
  doAssert payeeOf(effectFromJson(effectJsonOf(r.alice.roomEvents(), priv))) == rec, "the room carries the recipient"
  approve(2, priv)
  let (f10, ref10) = settleAndWatch(2, priv)
  doAssert f10.status == fsFinal, $f10
  for i in 0 .. 2: chains[i].refresh(i)
  doAssert chains[0].readMsig(a).balance == 2400.u128, "the vault paid: " & $chains[0].readMsig(a).balance
  block:
    let c = newHttpClient()
    defer: c.close()
    c.headers = newHttpHeaders({"Content-Type": "application/json"})
    let body = c.postContent(url, $(%*{"jsonrpc": "2.0", "id": 1, "method": "getTransaction",
                                       "params": [chains[2].txHashOf(ref10.id)]})).toLowerAscii()
    doAssert body.len > 200 and hexOf(paidTo) notin body, "the chain's copy does not name the private payee"
  echo "10. a private payee: proposed with its recipient, settled sealed to it; the chain's copy names no payee OK"

# ── 11. a deposit from outside the group (LEZ v0.4, exo-05f) ───────────────────
if v04:
  # anyone pays the vault's address from a public account (here Alice's own, as any outsider's):
  # Create bound the vault, so the zone publishes the credit for the group; the next settled
  # transaction collects it, from the cursor the room carries beside the note
  let payer = chains[0].payer()
  let before11 = chains[0].readMsig(a).balance
  let sent = outsiderPays(kss[0], payer, a, 2500.u128)
  waitFor("the outsider's deposit", proc(): bool = rpc.getTransaction(sent).known)
  let take = propose(0, MsigAction(kind: akTransfer, to: recipient, amount: 100.u128))
  approve(1, take)
  let (f11, _) = settleAndWatch(1, take)
  doAssert f11.status == fsFinal, $f11
  for i in 0 .. 2: chains[i].refresh(i)
  doAssert chains[2].readMsig(a).balance == before11 + 2500.u128 - 100.u128,
    "the deposit collected with the payment: " & $chains[2].readMsig(a).balance
  doAssert chains[1].inboundCursor.len > 0 and chains[2].inboundCursor == chains[1].inboundCursor,
    "the room carries the deposits' cursor beside the note"
  echo "11. an outsider's public payment to the vault, collected by the next settled transaction OK"

# ── 12. a Call from the room (LEZ v0.4, exo-0db) ──────────────────────────────
if v04:
  # the vault calls a program: the native token program at the vault's own balance, carrying a
  # transfer to the payee (programs/lez-msig/lez04/host/tests/v04_private_call.rs). rows[0] is the
  # target, the vault's own account, authorized by the multisig's seed inside the proof (D15, D16);
  # the payee is a declared public row, whose state the prover reads from the zone
  #
  # first the group's fee account (exo-8ef): each member reads its balance from the newest fee note
  # the room carries, against what the next private transaction takes at the zone's fee state. The
  # 50M top-up has paid seven transactions by now, at about 5.7M each, so it cannot pay an eighth:
  # the call would fail while proving. A member sees it, and tops it up.
  for i in 0 .. 2: chains[i].refresh(i)
  let fee0 = chains[1].feeStatus()
  doAssert fee0.funded and fee0.reserve > 0.u128 and fee0.low == (fee0.balance < fee0.reserve), $fee0
  doAssert chains[0].feeStatus().balance == fee0.balance and chains[2].feeStatus().balance == fee0.balance,
    "every member reads the same fee account from the room"
  echo "   the fee account holds ", fee0.balance, "; the next private transaction takes ", fee0.reserve,
       (if fee0.low: ": too low" else: "")
  if fee0.low:
    let sent = chains[0].topUp(50_000_000.u128)
    doAssert sent.ok, sent.error
    waitFor("the top-up included", proc(): bool = chains[0].included(sent.hash))
    doAssert chains[0].failure(sent.hash) == "", chains[0].failure(sent.hash)
    for i in 0 .. 2: chains[i].refresh(i)
    let fee1 = chains[2].feeStatus()
    doAssert not fee1.low and fee1.balance > fee0.balance, "Carol reads the topped-up fee account: " & $fee1
    echo "   Alice topped it up: ", fee1.balance, ", enough for ", fee1.covers
  let vaultBefore = chains[0].readMsig(a).balance
  let payeeBefore = rpc.getAccount(recipient).balance
  let call = MsigAction(kind: akCall, program: NativeTokenProgram,
                        rows: @[MsigRow(account: a, program: NativeTokenProgram),
                                MsigRow(account: recipient, program: NativeTokenProgram)],
                        data: nativeTransfer04(recipient, 250.u128))
  let viaCall = propose(1, call)
  let card = proposalOf(effectFromJson(effectJsonOf(r.alice.roomEvents(), viaCall)))
  doAssert card.action.kind == akCall and card.action.rows.len == 2 and card.action.rows[0].account == a,
    "the room carries the call, its rows and its data"
  doAssert drv.manifest(effectFromJson(effectJsonOf(r.alice.roomEvents(), viaCall))).touches.anyIt(it.target == Chain & ":" & hexOf(recipient)),
    "the card's manifest names every row it touches"
  approve(2, viaCall)
  doAssert intentState(r.alice.roomEvents(), roomDriverFor, viaCall) == "executable", "2 of 3"
  let (f12, ref12) = settleAndWatch(2, viaCall)
  doAssert f12.status == fsFinal, $f12
  waitFor("the payee credited by the call", proc(): bool = rpc.getAccount(recipient).balance == payeeBefore + 250.u128, 60)
  for i in 0 .. 2: chains[i].refresh(i)
  doAssert chains[0].readMsig(a).balance == vaultBefore - 250.u128 and chains[1].readMsig(a).balance == vaultBefore - 250.u128,
    "every member reads the call's debit from the note Carol sealed: " & $chains[0].readMsig(a).balance
  block:
    let c = newHttpClient()
    defer: c.close()
    c.headers = newHttpHeaders({"Content-Type": "application/json"})
    let body = c.postContent(url, $(%*{"jsonrpc": "2.0", "id": 1, "method": "getTransaction",
                                       "params": [chains[2].txHashOf(ref12.id)]})).toLowerAscii()
    doAssert body.len > 200, "the call is on chain"
    for m in config.members: doAssert hexOf(m.key) notin body, "a member's approval key is on chain"
  echo "12. a Call from the room: the vault called the native program with its own seed, the payee paid 250, every member reads the debit OK"

# ── 13. removing a member rotates the multisig (LEZ v0.4, D19, exo-3dc) ──────────
# Since LEZ v0.4.1 there is one v0.4 guest, and it rotates (D20): the rotation runs on the same
# program as every step above. A fresh room, so that the member who leaves is in no other lez-msig
# of it.
if v04:
  let rotProgram = program
  doAssert chains[0].rotates(), "the one v0.4.1 guest can rotate (D19, D20)"
  block:
    var r13 = newRoom3("/muster/1/lez-msig-rotation-e2e/" & $epochTime().int & "/proto")
    let ss = @[r13.alice, r13.bob, r13.carol]
    proc poll13() =
      for s in ss: s.poll()
    let ids13 = kss.mapIt(memberId(it))
    let ck13 = msigOpen(r13.alice, aliceKs, Chain, rotProgram, zone, members, 2, 0, true, private = true)
    poll13()
    r13.alice.msigJoin(aliceKs, ck13)
    poll13()
    doAssert joinInvited(r13.bob, bobKs) == 1 and joinInvited(r13.carol, room3CarolKs) == 1
    poll13()
    let cer13 = ceremonyOf(r13.alice.roomEvents(), r13.topic, ck13).get
    let gms13 = groupSecretOf(r13.alice.roomEvents(), aliceKs, r13.topic, ck13).get
    let config13 = configOf(cer13)
    # each member's seams: the multisig's, and any successor's, sealing their notes into the room
    proc seam(i: int, prog, gms, ck: seq[byte], cer: MsigCeremony, to: seq[string] = @[]): MsigPrivate =
      result = newMsigPrivate(rpc, url, kss[i], Chain, prog, PayerLabel, prover, gms, ck)
      let (s, ks, c) = (ss[i], kss[i], result)
      result.onNote = proc(n: int, note: seq[byte], hash: string) =
        s.publishNote(ks, cer, n, note, hash, to, cursor = c.inboundCursor)
      result.onFeeNote = proc(n: int, note: seq[byte], hash: string) =
        s.publishNote(ks, cer, n, note, hash, to, kind = "feenote")
    proc refresh13(c: MsigPrivate, i: int) =
      poll13()
      let ck = hexOf(c.createKey)
      let ln = latestNote(ss[i].roomEvents(), kss[i], r13.topic, ck)
      if ln.found: c.learn(ln.n, ln.note, ln.cursor)
      let fn = latestNote(ss[i].roomEvents(), kss[i], r13.topic, ck, kind = "feenote")
      if fn.found: c.learnFee(fn.n, fn.note)
    let old = @[seam(0, rotProgram, gms13, hexToBytes(ck13), cer13), seam(1, rotProgram, gms13, hexToBytes(ck13), cer13),
                seam(2, rotProgram, gms13, hexToBytes(ck13), cer13)]
    doAssert old[0].rotates(), "the next program can rotate"
    let a13 = old[0].derive()
    block:
      let sent = old[0].topUp(50_000_000.u128)
      doAssert sent.ok, sent.error
      waitFor("the top-up included", proc(): bool = old[0].included(sent.hash))
      doAssert old[0].failure(sent.hash) == "", old[0].failure(sent.hash)
    for i in 0 .. 2: old[i].refresh13(i)
    block:
      let sent = old[0].sendOp(borsh(MsigInstruction(kind: ikCreate, zone: zone, config: config13)))
      doAssert sent.ok, sent.error
      waitFor("the Create included", proc(): bool = old[0].included(sent.hash))
      doAssert old[0].failure(sent.hash) == "", old[0].failure(sent.hash)
    for i in 0 .. 2: old[i].refresh13(i)
    block:
      let sent = old[0].fund(5000.u128)
      doAssert sent.ok, sent.error
      waitFor("the deposit included", proc(): bool = old[0].included(sent.hash))
      doAssert old[0].failure(sent.hash) == "", old[0].failure(sent.hash)
    for i in 0 .. 2: old[i].refresh13(i)
    doAssert old[2].readMsig(a13).balance == 5000.u128
    let st13 = old[0].readMsig(a13).state
    let acct13 = LezMsigAccount(chain: Chain, program: rotProgram, createKey: hexToBytes(ck13), zone: zone, address: a13,
                                accountId: Chain & ":" & hexOf(a13), epoch: st13.epoch, config: st13.config, private: true)
    r13.alice.publishAuthored(aliceKs, accountDiscloseEvent(successorDisclosure(acct13, "treasury"), ids13[0]))
    poll13()
    let policy13 = "lez-msig@" & acct13.accountId
    # member i's client: its driver checks a rotation's successor with the secret sealed to it, its
    # prover deriving it
    proc driverFor13(i: int): DriverFor =
      result = proc(kind: string): Driver =
        let d = driverForPolicy(kind, reduceAccounts(ss[i].roomEvents()), proc(k: string): Driver = newUnsupportedDriver(k))
        if d of LezMsigDriver:
          let ld = LezMsigDriver(d)
          ld.successorCheck = proc(p: MsigProposal): string =
            successorRefusal(ss[i].roomEvents(), kss[i], r13.topic, ld.account, p,
                             proc(g, c: seq[byte]): seq[byte] = old[i].deriveWith(g, c))
        d
    echo "13. a private 2-of-3 on the program that can rotate: created, 5000 deposited, disclosed OK"

    # ── Alice proposes removing Carol; Bob re-derives the successor and approves; Carol cannot
    let drv13 = LezMsigDriver(driverFor13(0)(policy13))
    inc seqNo
    let rot = proposeRotation(r13.alice, aliceKs, driverFor13(0), policy13, drv13, st13,
                              rotationChanges(@[config13.members[2].key]), uint64(epochTime() * 1000) + ProposalTtlMs,
                              int64(epochTime()), seqNo, bindCtx(),
                              proc(g, c: seq[byte]): seq[byte] = old[0].deriveWith(g, c))
    poll13()
    doAssert groupSecretOf(r13.carol.roomEvents(), room3CarolKs, r13.topic, rot.createKey).isNone, "Carol holds no new secret"
    let gms2 = groupSecretOf(r13.bob.roomEvents(), bobKs, r13.topic, rot.createKey).get
    doAssert groupSecretOf(r13.alice.roomEvents(), aliceKs, r13.topic, rot.createKey).get == gms2
    doAssert liveContribute(r13.bob, bobKs, driverFor13(1), rot.intentId, "", "", bindCtx(), uint64(epochTime())) == "executable"
    echo "    Alice proposed removing Carol: the new secret sealed to Alice and Bob only; Bob re-derived ",
         rot.successor[0 ..< 8], "… and approved OK"

    # ── Bob settles: the fee sweep, then ONE transaction retires the vault and moves it ──
    let succCer = ceremonyOf(r13.alice.roomEvents(), r13.topic, rot.createKey).get
    let rec = rotationRecords(r13.alice.roomEvents()).filterIt(it.createKey == rot.createKey)[0]
    let succ = @[seam(0, rotProgram, gms2, hexToBytes(rot.createKey), succCer),
                 seam(1, rotProgram, gms2, hexToBytes(rot.createKey), succCer)]
    for i in 0 .. 1:
      let (s, ks, i0) = (ss[i], kss[i], i)
      old[i].successorFor = proc(ck: seq[byte]): MsigPrivate =
        doAssert hexOf(ck) == rot.createKey
        succ[i0]
      old[i].onRetired = proc(n: int, note: seq[byte], feeN: int, feeNote: seq[byte], hash: string) =
        s.publishRetired(ks, rec, n, note, feeN, feeNote, hash)
    let oldFeeBefore = feeAccountStatus(old[1].feeNote, 0.u128).balance
    block:
      old[1].refresh13(1)
      let st = LezMsigSettlement(settlementFor(drv13, old[1], Account(chain: Chain, form: afPublic, id: "")))
      var contribs: seq[SettleContribution]
      for e in r13.alice.roomEvents():
        let p = e.key.split('/')
        if p.len >= 4 and p[0] == "intent" and p[1] == rot.intentId and p[2] == "sig":
          contribs.add (contributor: p[3], bytes: hexToBytes(e.value))
      let d1 = LezMsigDriver(driverFor13(1)(policy13))
      let asm0 = st.assemble(d1, effectFromJson(effectJsonOf(r13.alice.roomEvents(), rot.intentId)), contribs)
      doAssert asm0.ok, asm0.error & ": " & asm0.detail
      let txRef = st.submit(asm0.tx, bobKs)
      var f: Finality
      let until = epochTime() + 900
      while true:
        f = st.watch(txRef)
        if f.status != fsPending or epochTime() > until: break
        sleep(2000)
      doAssert f.status == fsFinal, $f
      r13.bob.publish(finalEvent(rot.intentId))   # as the settler's module does
    poll13()
    # from here the old multisig's notes go to the members who stay (msigMembersNow in the module)
    for i in 0 .. 1:
      let (s, ks, c) = (ss[i], kss[i], old[i])
      old[i].onNote = proc(n: int, note: seq[byte], hash: string) =
        s.publishNote(ks, cer13, n, note, hash, rec.members, cursor = c.inboundCursor)
    for i in 0 .. 1:
      old[i].refresh13(i)
      succ[i].refresh13(i)
    let retired = old[0].readMsig(a13)
    doAssert retired.retired and retired.successor == hexToBytes(rot.successor) and retired.balance == 0.u128,
      "Alice reads the old vault retired, naming its successor, empty"
    for i in 0 .. 1:
      let rd = succ[i].readMsig(@[])
      doAssert rd.found and rd.balance == 5000.u128 and rd.state.config.members.len == 2 and
               rd.state.config.memberOf(config13.members[2].key).isNone and rd.state.epoch == st13.epoch + 1 and
               rd.state.createKey == hexToBytes(rot.createKey),
        "member " & $i & " reads the successor: the whole 5000, without Carol, at the next epoch"
    doAssert succ[0].deriveWith(gms2, hexToBytes(rot.createKey)) == hexToBytes(rot.successor)
    let feeNow = feeAccountStatus(succ[1].feeNote, 0.u128).balance
    doAssert succ[1].feeNote.len > 0 and feeNow > 0.u128 and feeNow < oldFeeBefore,
      "the fee account moved to the successor's, which paid the sweep and the rotation: " & $feeNow
    doAssert feeAccountStatus(old[0].feeNote, 0.u128).balance == 0.u128, "nothing left in the old fee account"
    echo "    the fee account swept, then ONE transaction: the vault retired, the successor created without Carol, 5000 moved OK"

    # ── Carol cannot open the successor, and loses the room ──
    doAssert latestNote(r13.carol.roomEvents(), room3CarolKs, r13.topic, rot.createKey).found == false, "Carol reads no successor note"
    doAssert old[2].deriveWith(gms13, hexToBytes(rot.createKey)) != hexToBytes(rot.successor),
      "from the old secret, the successor's create key derives another account"
    let carolOld = latestNote(r13.carol.roomEvents(), room3CarolKs, r13.topic, ck13)
    doAssert carolOld.n < latestNote(r13.alice.roomEvents(), aliceKs, r13.topic, ck13).n, "Carol never received the retired note"
    let holders13 = r13.alice.members().mapIt(hexOf(it.toBytes()))
    let due = msigRemovalsDue(r13.alice.roomEvents(), r13.topic, holders13, ids13[0])
    doAssert due == @[(ids13[2], rot.intentId)], "Alice's client re-keys Carol out: " & $due
    r13.alice.expelAs(aliceKs, room3CarolKs.encIdentity())
    poll13()
    doAssert ids13[2] notin r13.alice.members().mapIt(hexOf(it.toBytes())), "Carol is out of the room"
    let succAcct = successorAccount(rec, acct13, succ[0].readMsig(@[]).state)
    r13.alice.publishAuthored(aliceKs, accountDiscloseEvent(successorDisclosure(succAcct, "treasury"), ids13[0]))
    poll13()
    doAssert not r13.carol.roomEvents().anyIt(it.key.contains(hexOf(succAcct.address))),
      "Carol cannot read the successor's disclosure, made after she left"
    echo "    Carol holds nothing that opens the successor, and the room re-keyed her out OK"

    # ── the remaining two pay from the successor ──
    let policySucc = "lez-msig@" & succAcct.accountId
    let dSucc = LezMsigDriver(driverFor13(0)(policySucc))
    doAssert dSucc.account.lineage == @[hexToBytes(ck13)], "the successor carries the old create key"
    inc seqNo
    let pSucc = newMsigProposal(r13.bob.roomEvents(), bobKs, dSucc, succ[1].readMsig(@[]).state,
                                MsigAction(kind: akTransfer, to: recipient, amount: 1200.u128), uint64(epochTime() * 1000) + ProposalTtlMs)
    let (paySucc, _) = liveMsigPropose(r13.bob, bobKs, driverFor13(1), policySucc, dSucc, pSucc, int64(epochTime()), seqNo, bindCtx())
    poll13()
    doAssert liveContribute(r13.alice, aliceKs, driverFor13(0), paySucc, "", "", bindCtx(), uint64(epochTime())) == "executable"
    let payeeBefore = rpc.getAccount(recipient).balance
    block:
      succ[0].refresh13(0)
      let st = LezMsigSettlement(settlementFor(dSucc, succ[0], Account(chain: Chain, form: afPublic, id: "")))
      var contribs: seq[SettleContribution]
      for e in r13.alice.roomEvents():
        let p = e.key.split('/')
        if p.len >= 4 and p[0] == "intent" and p[1] == paySucc and p[2] == "sig":
          contribs.add (contributor: p[3], bytes: hexToBytes(e.value))
      let asm1 = st.assemble(dSucc, effectFromJson(effectJsonOf(r13.alice.roomEvents(), paySucc)), contribs)
      doAssert asm1.ok, asm1.error & ": " & asm1.detail
      let txRef = st.submit(asm1.tx, aliceKs)
      var f: Finality
      let until = epochTime() + 600
      while true:
        f = st.watch(txRef)
        if f.status != fsPending or epochTime() > until: break
        sleep(2000)
      doAssert f.status == fsFinal, $f
    waitFor("the payee credited from the successor", proc(): bool = rpc.getAccount(recipient).balance == payeeBefore + 1200.u128, 60)
    for i in 0 .. 1: succ[i].refresh13(i)
    doAssert succ[1].readMsig(@[]).balance == 3800.u128, "Bob reads 3800 at the successor"
    echo "    the remaining two paid 1200 from the successor OK"

    # ── a late deposit to the retired address, swept forward ──
    let payer = old[0].payer()
    let late = outsiderPays(kss[0], payer, a13, 700.u128)
    waitFor("the late deposit to the retired address", proc(): bool = rpc.getTransaction(late).known)
    let steward = sweepSteward(rec)
    let si = (if steward == ids13[0]: 0 else: 1)
    old[si].refresh13(si)
    succ[si].refresh13(si)
    block:
      let sent = old[si].sweepTo(succ[si])
      doAssert sent.ok, sent.error
      waitFor("the sweep included", proc(): bool = old[si].included(sent.hash))
      doAssert old[si].failure(sent.hash) == "", old[si].failure(sent.hash)
    for i in 0 .. 1:
      old[i].refresh13(i)
      succ[i].refresh13(i)
    doAssert succ[1 - si].readMsig(@[]).balance == 3800.u128 + 700.u128, "the deposit reached the successor"
    doAssert old[1 - si].readMsig(a13).retired and old[1 - si].readMsig(a13).balance == 0.u128, "the old vault stays retired, empty"
    block:
      let sent = old[si].sweepTo(succ[si])
      doAssert sent.ok, sent.error
      waitFor("the second sweep", proc(): bool = old[si].included(sent.hash))
      doAssert "nothing-to-sweep" in old[si].failure(sent.hash), "nothing more to sweep: " & old[si].failure(sent.hash)
    echo "    an outsider's 700 to the retired address, swept forward by ", (if si == 0: "Alice" else: "Bob"),
         "'s client; nothing more to sweep after OK"
    echo "13. removing a member rotated the private multisig: vault and fee account to a successor Carol cannot open OK"

    # ── 14. a time-locked 2-of-2 removes a member: queued, then executed as a rotation ──
    # The successor is Alice and Bob, 2 of 2. With a time lock, the rotation's Queue is an ordinary
    # instruction and only its ExecuteQueued goes to the prover's rotate mode; the threshold falls
    # to what fits (1 of 1), and Bob, who leaves, approves his own removal.
    proc settle14(i: int, seamI: MsigPrivate, d: LezMsigDriver, id: string): Finality =
      seamI.refresh13(i)
      let st = LezMsigSettlement(settlementFor(d, seamI, Account(chain: Chain, form: afPublic, id: "")))
      # a dev-mode proof takes seconds: the Queue lands well inside two minutes, so the lock is
      # waited out here, not the default proving budget of real proofs (exo-30b)
      if getEnv("RISC0_DEV_MODE", "1") == "1": st.queueSlackMs = 120_000
      var contribs: seq[SettleContribution]
      for e in r13.alice.roomEvents():
        let p = e.key.split('/')
        if p.len >= 4 and p[0] == "intent" and p[1] == id and p[2] == "sig":
          contribs.add (contributor: p[3], bytes: hexToBytes(e.value))
      let asm2 = st.assemble(d, effectFromJson(effectJsonOf(r13.alice.roomEvents(), id)), contribs)
      doAssert asm2.ok, asm2.error & ": " & asm2.detail
      let txRef = st.submit(asm2.tx, kss[i])
      let until = epochTime() + 900
      while true:
        result = st.watch(txRef)
        if result.status != fsPending or epochTime() > until: break
        sleep(2000)
    block:
      for i in 0 .. 1: succ[i].refresh13(i)
      # eight private transactions have spent most of the first top-up: Alice tops it up
      let tu = succ[0].topUp(50_000_000.u128)
      doAssert tu.ok, tu.error
      waitFor("the successor's top-up", proc(): bool = succ[0].included(tu.hash))
      doAssert succ[0].failure(tu.hash) == "", succ[0].failure(tu.hash)
      for i in 0 .. 1: succ[i].refresh13(i)
      inc seqNo
      let lockP = newMsigProposal(r13.alice.roomEvents(), aliceKs, dSucc, succ[0].readMsig(@[]).state,
                                  MsigAction(kind: akConfig, changes: @[MsigChange(kind: ccSetTimelock, timelockMs: 60_000)]),
                                  uint64(epochTime() * 1000) + ProposalTtlMs)
      let (lockId, _) = liveMsigPropose(r13.alice, aliceKs, driverFor13(0), policySucc, dSucc, lockP, int64(epochTime()), seqNo, bindCtx())
      poll13()
      doAssert liveContribute(r13.bob, bobKs, driverFor13(1), lockId, "", "", bindCtx(), uint64(epochTime())) == "executable"
      let fl = settle14(0, succ[0], dSucc, lockId)
      doAssert fl.status == fsFinal, $fl
      r13.alice.publish(finalEvent(lockId))
      poll13()
      for i in 0 .. 1: succ[i].refresh13(i)
      doAssert succ[1].readMsig(@[]).state.config.timelockMs == 60_000, "a one-minute time lock"
    let bobKey = config13.members[1].key
    let stS = succ[0].readMsig(@[]).state
    let (k14, lowered) = rotationThreshold(stS.config, @[bobKey])
    doAssert (k14, lowered) == (1'u32, true), "a 2-of-2 removing one falls to 1 of 1"
    inc seqNo
    let dS2 = LezMsigDriver(driverFor13(0)(policySucc))
    let rot14 = proposeRotation(r13.alice, aliceKs, driverFor13(0), policySucc, dS2, stS, rotationChanges(@[bobKey], k14),
                                uint64(epochTime() * 1000) + ProposalTtlMs, int64(epochTime()), seqNo, bindCtx(),
                                proc(g, c: seq[byte]): seq[byte] = succ[0].deriveWith(g, c))
    poll13()
    doAssert liveContribute(r13.bob, bobKs, driverFor13(1), rot14.intentId, "", "", bindCtx(), uint64(epochTime())) == "executable",
      "Bob, who leaves, approves his own removal"
    let rec14 = rotationRecords(r13.alice.roomEvents()).filterIt(it.createKey == rot14.createKey)[0]
    let cer14 = ceremonyOf(r13.alice.roomEvents(), r13.topic, rot14.createKey).get
    let gms3 = groupSecretOf(r13.alice.roomEvents(), aliceKs, r13.topic, rot14.createKey).get
    let succ2 = seam(0, rotProgram, gms3, hexToBytes(rot14.createKey), cer14)
    succ[0].successorFor = proc(ck: seq[byte]): MsigPrivate = succ2
    succ[0].onRetired = proc(n: int, note: seq[byte], feeN: int, feeNote: seq[byte], hash: string) =
      r13.alice.publishRetired(aliceKs, rec14, n, note, feeN, feeNote, hash)
    let started = epochTime()
    let f14 = settle14(0, succ[0], dS2, rot14.intentId)
    doAssert f14.status == fsFinal, $f14
    succ2.refresh13(0)
    let rd14 = succ2.readMsig(@[])
    doAssert rd14.found and rd14.state.config.members.len == 1 and rd14.state.config.threshold == 1 and
             rd14.balance == 3800.u128 + 700.u128, "the second successor: Alice alone, 1 of 1, the whole 4500"
    doAssert succ[0].readMsig(@[]).retired, "the first successor is retired in turn"
    echo "14. a time-locked 2-of-2 removed Bob: queued as an ordinary instruction, then executed as a rotation, ",
         int(epochTime() - started), " s; Alice alone, 1 of 1, holds the whole 4500 OK"

    # ── 15. adding a member to a private multisig (exo-7bb) ──
    # Bob left the multisig in 14 but not the room. He shares a LEZ account of his own (exo-1f9),
    # Alice proposes adding it as his approval key with a threshold of 2, and the 1-of-1 settles it
    # through the prover: a private configuration change on chain. Alice's client then seals the group
    # secret and the newest notes to Bob (gmsAddsDue), and a payment needs both of them.
    # each member's driver as the module builds it: the room's lez-msig accounts reconciled to the
    # configuration changes executed since their disclosure (reconcileLezMsig), so an added member counts
    proc driverFor15(i: int): DriverFor =
      result = proc(kind: string): Driver =
        let evs = ss[i].roomEvents()
        driverForPolicy(kind, reconcileLezMsig(evs, reduceAccounts(evs)), proc(k: string): Driver = newUnsupportedDriver(k))
    block:
      let acct14 = successorAccount(rec14, succAcct, rd14.state)
      r13.alice.publishAuthored(aliceKs, accountDiscloseEvent(successorDisclosure(acct14, "treasury"), ids13[0]))
      let bobShared = discloseAccount(r13.bob, bobKs, "lez-account/0", Chain, name = "bob")
      poll13()
      let policy15 = "lez-msig@" & acct14.accountId
      let d15 = LezMsigDriver(driverFor13(0)(policy15))
      inc seqNo
      let addP = newMsigProposal(r13.alice.roomEvents(), aliceKs, d15, succ2.readMsig(@[]).state,
                                 MsigAction(kind: akConfig, changes: @[
                                   MsigChange(kind: ccAddMember, member: MsigMember(key: bobShared.key, roles: RoleAll, weight: 1)),
                                   MsigChange(kind: ccSetThreshold, threshold: 2)]),
                                 uint64(epochTime() * 1000) + ProposalTtlMs)
      let (addId, _) = liveMsigPropose(r13.alice, aliceKs, driverFor13(0), policy15, d15, addP, int64(epochTime()), seqNo, bindCtx())
      poll13()
      doAssert intentState(r13.alice.roomEvents(), driverFor13(0), addId) == "executable", "Alice alone is 1 of 1"
      # the lock from 14 carries over: the add queues, then executes
      let fa = settle14(0, succ2, d15, addId)
      doAssert fa.status == fsFinal, $fa
      r13.alice.publish(finalEvent(addId))
      poll13()
      succ2.refresh13(0)
      let st15 = succ2.readMsig(@[]).state
      doAssert st15.config.members.len == 2 and st15.config.threshold == 2 and st15.config.memberOf(bobShared.key).isSome,
        "on chain: Alice and Bob's shared account, 2 of 2"
      # the account as the room disclosed it, before the add: the room's fold applies the executed add
      # to it, as a member's module does (msig_members, Reconcile)
      let added = acct14
      doAssert memberIdsNow(r13.alice.roomEvents(), r13.topic, added) == @[ids13[0], ids13[1]], "the room counts Bob in"
      doAssert gmsAddsDue(r13.alice.roomEvents(), r13.topic, added, ids13[0]) == @[ids13[1]], "Alice's client owes Bob the secret"
      doAssert groupSecretOf(r13.bob.roomEvents(), bobKs, r13.topic, rot14.createKey).isNone, "Bob holds no secret before"
      r13.alice.sealGroupSecretTo(aliceKs, rot14.createKey, gms3, ids13[1])
      let now15 = memberIdsNow(r13.alice.roomEvents(), r13.topic, added)
      let ln = latestNote(r13.alice.roomEvents(), aliceKs, r13.topic, rot14.createKey, now15)
      r13.alice.sealNoteTo(aliceKs, rot14.createKey, ln.n, ln.note, ln.hash, ids13[1], cursor = ln.cursor)
      let fn = latestNote(r13.alice.roomEvents(), aliceKs, r13.topic, rot14.createKey, now15, kind = "feenote")
      r13.alice.sealNoteTo(aliceKs, rot14.createKey, fn.n, fn.note, fn.hash, ids13[1], kind = "feenote")
      poll13()
      doAssert gmsAddsDue(r13.alice.roomEvents(), r13.topic, added, ids13[0]).len == 0, "once"
      let bobGms = groupSecretOf(r13.bob.roomEvents(), bobKs, r13.topic, rot14.createKey, now15)
      doAssert bobGms.isSome and bobGms.get == gms3, "Bob opens the group secret"
      let bob15 = seam(1, rotProgram, gms3, hexToBytes(rot14.createKey), cer14, now15)
      bob15.refresh13(1)
      let rdB = bob15.readMsig(@[])
      doAssert rdB.found and rdB.balance == 4500.u128 and rdB.state.config.threshold == 2, "Bob reads the multisig: 4500, 2 of 2"
      echo "15. Alice added Bob's shared account through the private 1-of-1, 2 of 2 now; Bob opens the secret and reads 4500 OK"
      # a payment proposed by Bob, with his shared account's key, and approved by Alice: both count
      for i in 0 .. 1: (if i == 0: succ2.refresh13(0) else: bob15.refresh13(1))
      let d15b = LezMsigDriver(driverFor15(1)(policy15))
      inc seqNo
      let pay15 = newMsigProposal(r13.bob.roomEvents(), bobKs, d15b, bob15.readMsig(@[]).state,
                                  MsigAction(kind: akTransfer, to: recipient, amount: 1000.u128), uint64(epochTime() * 1000) + ProposalTtlMs)
      let (payId, _) = liveMsigPropose(r13.bob, bobKs, driverFor15(1), policy15, d15b, pay15, int64(epochTime()), seqNo, bindCtx())
      poll13()
      doAssert intentState(r13.alice.roomEvents(), driverFor15(0), payId) != "executable", "Bob alone is 1 of 2"
      let got15 = liveContribute(r13.alice, aliceKs, driverFor15(0), payId, "", "", bindCtx(), uint64(epochTime()))
      doAssert got15 == "executable", "Alice's approval of Bob's proposal: " & got15
      let payeeBefore = rpc.getAccount(recipient).balance
      let fp = settle14(1, bob15, d15b, payId)
      doAssert fp.status == fsFinal, $fp
      waitFor("the payee credited by the 2-of-2", proc(): bool = rpc.getAccount(recipient).balance == payeeBefore + 1000.u128, 120)
      bob15.refresh13(1)
      doAssert bob15.readMsig(@[]).balance == 3500.u128
      echo "    Bob proposed with his shared account, Alice approved, Bob's client proved and settled 1000 OK"

echo "lez_msig_private_e2e: all passed"
