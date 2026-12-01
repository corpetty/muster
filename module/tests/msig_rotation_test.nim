## Removing a member from a PRIVATE lez-msig rotates it, in the room (D19, exo-3dc;
## src/coordination/msig_rotation.nim, docs/design/lez-msig.md §7 "D19 in detail"). No chain: the
## prover's derive is a stand-in any holder of the secret computes the same, and the rotation is
## final in the room once its settler reports it (settlement against a zone: lez_msig_private_e2e
## §13). Alice, Bob and Carol share a room and a private 2-of-3:
##   1. Alice proposes removing Carol: a fresh create key and group secret; the secret sealed to
##      Alice and Bob and to no one else (Carol, the outsider and the program get no copy); the
##      successor the proposal names derives from it; the room reads the successor as a ceremony
##      already joined, which nobody creates; proposing is Alice's own approval;
##   2. Bob's client re-derives the successor from the secret sealed to him and approves: 2 of 3;
##   3. refusals, nothing signed: Carol holds no copy of the new secret; a successor that does not
##      derive from the sealed secret; a secret also sealed to the member who leaves; a record the
##      proposer did not write; a client with no way to check; a rotation of a public multisig;
##      the proposer removing themselves;
##   4. once final: the room's copy of the config drops Carol at the next epoch, Carol is due to be
##      re-keyed out by Alice's client, the old account reads as retired; the retired note goes to
##      Alice and Bob only; the successor, disclosed, carries the old create key in its lineage, so
##      each member's approval key for it is the one they already hold.
## Needs the secp closure + libsodium.

import std/[json, options, sequtils, strutils, tables, algorithm]
import ../src/crypto/keystore
import ../src/crypto/curve25519
import ../src/hashing/sha256
import ../src/log/log
import ../src/drivers/driver
import ../src/drivers/lez_msig
import ../src/drivers/kinds
import ../src/lez/msig
import ../src/coordination/session
import ../src/coordination/intent_events
import ../src/coordination/intents
import ../src/coordination/accounts
import ../src/coordination/authorship
import ../src/coordination/msig_room
import ../src/coordination/msig_members
import ../src/coordination/msig_rotation
import ./probes/live_room

proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)
proc hx(b: openArray[byte]): string = hexOf(b)
proc unhexBytes(h: string): seq[byte] =
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))

var fails = 0
template check(cond: bool, what: string) =
  if cond: echo "  ok   ", what
  else:
    echo "  FAIL ", what
    inc fails

const Chain = "lez:local"
let program = fill(0x11)
let zone = fill(0x2e)
let kss = @[Keystore(aliceKs), Keystore(bobKs), Keystore(room3CarolKs)]
let ids = kss.mapIt(hx(it.encIdentity().toBytes()))
var r = newRoom3("/muster/1/msig-rotation/proto")
let sessions = @[r.alice, r.bob, r.carol]
proc pollAll() = (for s in sessions: s.poll())
proc evs(i = 0): seq[Event] = (pollAll(); sessions[i].roomEvents())

# the prover's derive, as every holder of a group secret computes it (a stand-in: one function of
# the secret and the create key, at this program)
let honest: SuccessorDerive = proc(gms, ck: seq[byte]): seq[byte] = @(sha256(program & gms & ck))

# ── the private 2-of-3 ────────────────────────────────────────────────────────
let ck = r.alice.msigOpen(aliceKs, Chain, program, zone, ids.mapIt((it, RoleAll, 1'u16)), 2, 0, true, private = true)
pollAll()
r.alice.msigJoin(aliceKs, ck)
r.bob.msigJoin(bobKs, ck)
r.carol.msigJoin(room3CarolKs, ck)
let cer = ceremonyOf(evs(), r.topic, ck).get
doAssert cer.ready
let address = fill(0x33)
let acct = LezMsigAccount(chain: Chain, program: program, createKey: unhexBytes(ck), zone: zone, address: address,
                          accountId: Chain & ":" & hx(address), epoch: 3, config: configOf(cer), private: true)
r.alice.publishAuthored(aliceKs, accountDiscloseEvent(RoomAccount(family: LezMsigFamily, chain: Chain,
  address: hx(address), label: "treasury", signers: acct.config.members.mapIt(hx(it.key)),
  threshold: 2, config: configJsonOf(acct)), ids[0]))
pollAll()
let policy = "lez-msig@" & acct.accountId
let state = MsigState(version: 1, zone: zone, createKey: acct.createKey, epoch: 3, config: acct.config,
                      consumed: newSeq[byte](32))
proc carolKey(): seq[byte] = room3CarolKs.lezMemberKey(msigLabel(acct.createKey))

proc driverForMember(i: int, derive = honest, hook = true): DriverFor =
  ## Member i's client: its drivers check a rotation's successor against the secret sealed to it.
  result = proc(kind: string): Driver =
    let d = driverForPolicy(kind, reduceAccounts(evs(i)), proc(k: string): Driver = newUnsupportedDriver(k))
    if hook and d of LezMsigDriver:
      let ld = LezMsigDriver(d)
      ld.successorCheck = proc(p: MsigProposal): string =
        successorRefusal(evs(i), kss[i], r.topic, ld.account, p, derive)
    d
let drv = LezMsigDriver(driverForMember(0)(policy))
var seqNo = 100'u64
proc rotate(i: int, changes: seq[MsigChange], derive = honest, dfor: DriverFor = nil): tuple[intentId, approval, createKey, successor: string] =
  inc seqNo
  let df = (if dfor != nil: dfor else: driverForMember(i))
  proposeRotation(sessions[i], kss[i], df, policy, LezMsigDriver(df(policy)), state,
                  changes, 9_000_000_000_000'u64, 1_000, seqNo, bindCtx(), derive)
proc approve(i: int, id: string, dfor: DriverFor): string =
  liveContribute(sessions[i], kss[i], dfor, id, "", "", bindCtx(), 1_000)

echo "1. Alice proposes removing Carol"
let rot = rotate(0, rotationChanges(@[carolKey()]))
pollAll()
let rec = rotationRecords(evs()).filterIt(it.createKey == rot.createKey)
check(rec.len == 1 and rec[0].parent == ck and rec[0].author == ids[0], "the successor is recorded, by Alice, for this multisig")
check(sorted(rec[0].members) == sorted(@[ids[0], ids[1]]) and rec[0].removed == @[ids[2]], "Alice and Bob stay; Carol leaves")
let gA = groupSecretOf(evs(0), aliceKs, r.topic, rot.createKey)
let gB = groupSecretOf(evs(1), bobKs, r.topic, rot.createKey)
check(gA.isSome and gA == gB and gA.get.len == 32, "Alice and Bob open the same new group secret")
check(groupSecretOf(evs(2), room3CarolKs, r.topic, rot.createKey).isNone, "Carol holds no copy")
var s71, s72: array[32, byte]
for j in 0 ..< 32: (s71[j] = 0x71; s72[j] = 0x72)
check(groupSecretOf(evs(), newInMemoryKeystore(s71, s72), r.topic, rot.createKey).isNone, "nor does anyone outside the room")
check(not evs().anyIt(it.key == "lmsig/" & rot.createKey & "/gms/" & ids[2]), "no copy was sealed to Carol at all")
check(gA.get != groupSecretOf(evs(0), aliceKs, r.topic, ck).get, "a new secret, not the old one")
check(hx(honest(gA.get, unhexBytes(rot.createKey))) == rot.successor, "the successor derives from it")
let succCer = ceremonyOf(evs(), r.topic, rot.createKey)
check(succCer.isSome and succCer.get.successorOf == ck and succCer.get.ready and
      sorted(succCer.get.members) == sorted(@[ids[0], ids[1]]), "the room reads the successor as a ceremony already joined")
check(joinInvited(r.alice, aliceKs) == 0 and joinInvited(r.bob, bobKs) == 0, "nobody joins it: their keys carry over")
let eff = effectFromJson(effectJsonOf(evs(), rot.intentId))
let p = proposalOf(eff)
check(p.action.kind == akRotate and hx(p.action.successorKey) == rot.createKey and hx(p.action.successor) == rot.successor and
      p.epoch == 3, "the proposal is a Rotate naming them, at the multisig's epoch")
check(not rot.approval.startsWith("refused") and rot.approval.len > 0, "proposing is Alice's own approval: " & rot.approval)
check(intentState(evs(), driverForMember(0), rot.intentId) != "executable", "one approval of two")

echo "2. Bob re-derives the successor and approves"
check(approve(1, rot.intentId, driverForMember(1)) == "executable", "2 of 3: executable")

echo "3. refusals, nothing signed"
block:
  # someone who neither stays nor leaves holds no copy, and cannot check it
  var s71, s72: array[32, byte]
  for j in 0 ..< 32: (s71[j] = 0x73; s72[j] = 0x74)
  let other = newInMemoryKeystore(s71, s72)
  let why = successorRefusal(evs(), other, r.topic, acct, p, honest)
  check("no copy of the successor's group secret" in why, "a client holding no copy cannot check it: " & why)
# the member who leaves holds no copy either, and may approve their own removal: those who stay checked
let carolSays = approve(2, rot.intentId, driverForMember(2))
check(carolSays == "executable", "Carol, who leaves, approves her own removal: " & carolSays)
# a proposer who names a successor the sealed secret does not derive
let lying: SuccessorDerive = proc(gms, ck: seq[byte]): seq[byte] = fill(0x77)
try:
  discard rotate(0, rotationChanges(@[carolKey()]), lying)
  check(false, "Alice's own client proposes it")
except ValueError as e: check("does not derive" in e.msg, "Alice's own client refuses to propose it: " & e.msg)
# a client that does not check (a dishonest proposer's) puts it to the room anyway
let unchecked = proc(kind: string): Driver =
  let d = driverForPolicy(kind, reduceAccounts(evs(0)), proc(k: string): Driver = newUnsupportedDriver(k))
  if d of LezMsigDriver: LezMsigDriver(d).successorCheck = proc(p: MsigProposal): string = ""
  d
let bad = rotate(0, rotationChanges(@[carolKey()]), lying, unchecked)
let bobBad = approve(1, bad.intentId, driverForMember(1))
check(bobBad.startsWith("refused") and "does not derive" in bobBad, "Bob refuses: " & bobBad)
# a secret also sealed to the member who leaves
let leak = rotate(0, rotationChanges(@[carolKey()]))
r.alice.sealGroupSecretTo(aliceKs, leak.createKey, groupSecretOf(evs(0), aliceKs, r.topic, leak.createKey).get, ids[2])
pollAll()
let bobLeak = approve(1, leak.intentId, driverForMember(1))
check(bobLeak.startsWith("refused") and "does not stay" in bobLeak, "sealed to Carol too: " & bobLeak)
# a record someone other than the proposer wrote (Bob writes one for Alice's proposal's successor)
block:
  var ck3 = fill(0x5a)
  let g3 = fill(0x5b)
  let a3 = honest(g3, ck3)
  var forged = MsigRotation(parent: ck, createKey: hx(ck3), author: ids[1], successor: hx(a3), members: @[ids[0], ids[1]],
                            removed: @[ids[2]])
  forged.keys[ids[0]] = hx(aliceKs.lezMemberKey(msigLabel(acct.createKey)))
  forged.keys[ids[1]] = hx(bobKs.lezMemberKey(msigLabel(acct.createKey)))
  r.bob.publishAuthored(bobKs, rotationEvent(forged))
  r.bob.sealGroupSecretTo(bobKs, hx(ck3), g3, ids[0])
  r.bob.sealGroupSecretTo(bobKs, hx(ck3), g3, ids[1])
  pollAll()
  let pp = MsigProposal(multisig: address, zone: zone, epoch: 3, nonce: 40,
                        action: MsigAction(kind: akRotate, successorKey: ck3, successor: a3,
                                           changes: rotationChanges(@[carolKey()])),
                        expiresMs: 9_000_000_000_000'u64, proposer: aliceKs.lezMemberKey(msigLabel(acct.createKey)))
  let why = successorRefusal(evs(0), aliceKs, r.topic, acct, pp, honest)
  check("not written by the rotation's proposer" in why, "a record the proposer did not write: " & why)
# a seal someone else publishes under the successor's key blocks nothing (only the proposer's count)
block:
  let rot2 = rotate(0, rotationChanges(@[carolKey()]))
  r.carol.sealGroupSecretTo(room3CarolKs, rot2.createKey, fill(0x66), ids[2])
  r.carol.sealGroupSecretTo(room3CarolKs, rot2.createKey, fill(0x66), ids[1])
  pollAll()
  check(evs().anyIt(it.key == "lmsig/" & rot2.createKey & "/gms/" & ids[2]), "Carol published a seal to herself")
  check(groupSecretOf(evs(1), bobKs, r.topic, rot2.createKey) == groupSecretOf(evs(0), aliceKs, r.topic, rot2.createKey),
        "Bob still opens Alice's secret, not Carol's")
  check(approve(1, rot2.intentId, driverForMember(1)) == "executable", "Carol's junk seals do not block the rotation")
  # a competing record for the same successor, from a member who did not propose it, is ignored;
  # and every member's fold, in any order, reads the same records and the same successor ceremony
  var rival = rotationRecords(evs()).filterIt(it.createKey == rot2.createKey)[0]
  rival.author = ids[1]
  rival.successor = hx(fill(0x99))
  r.bob.publishAuthored(bobKs, rotationEvent(rival))
  pollAll()
  let recs = rotationRecords(evs()).filterIt(it.createKey == rot2.createKey)
  check(recs.len == 1 and recs[0].author == ids[0] and recs[0].successor == rot2.successor,
        "Bob's competing record for Alice's successor is ignored")
  proc shape(x: seq[MsigRotation]): seq[string] = x.mapIt(it.parent & it.createKey & it.author & it.successor)
  var rev = evs()
  rev.reverse()
  check(shape(rotationRecords(rev)) == shape(rotationRecords(evs())), "records fold the same in either order")
  check(ceremonies(rev, r.topic).mapIt(it.createKey & it.opener & it.successor) ==
        ceremonies(evs(), r.topic).mapIt(it.createKey & it.opener & it.successor), "so do the ceremonies")
  for i in 0 .. 2:
    check(shape(rotationRecords(evs(i))) == shape(rotationRecords(evs(0))), "member " & $i & " folds the same records")
# the threshold after: kept while it fits, lowered to what fits when it no longer does, or chosen
block:
  let two = MsigConfig(members: acct.config.members[0 .. 1], threshold: 2, openExecution: true, actions: ActAll)
  check(rotationThreshold(acct.config, @[carolKey()]) == (0'u32, false), "a 2-of-3 removing one stays 2 of 2")
  check(rotationThreshold(two, @[two.members[1].key]) == (1'u32, true), "a 2-of-2 removing one becomes 1 of 1, said so")
  check(rotationThreshold(two, @[two.members[1].key], 1) == (1'u32, false), "or what the person chose")
  check(applyChanges(two, rotationChanges(@[two.members[1].key], 1)).members.len == 1, "which the program takes")
let noHook = approve(1, leak.intentId, driverForMember(1, hook = false))
check(noHook.startsWith("refused") and "cannot check the successor" in noHook, "a client with no check: " & noHook)
block:
  var pub = acct
  pub.private = false
  check("for a private multisig" in newLezMsigDriver(pub).signRefusal(eff), "a public multisig does not rotate")
  try:
    discard rotate(2, rotationChanges(@[carolKey()]))
    check(false, "Carol cannot propose her own removal")
  except ValueError as e: check("another member proposes your removal" in e.msg, "Carol proposing her own removal: " & e.msg)

echo "4. once the rotation is final"
r.alice.publish(finalEvent(rot.intentId))
pollAll()
let now = lezMsigNow(evs(), acct)
check(now.account.epoch == 4 and now.account.config.memberOf(carolKey()).isNone and now.account.config.members.len == 2,
      "the room's copy drops Carol at the next epoch")
let rotated = rotationOf(evs(), r.topic, acct)
check(rotated.isSome and rotated.get.rot.createKey == rot.createKey, "the old account reads as rotated, naming its successor")
let holders = sessions[0].members().mapIt(hx(it.toBytes()))
check(msigRemovalsDue(evs(), r.topic, holders, ids[0]) == @[(ids[2], rot.intentId)], "Alice's client re-keys Carol out")
check(msigRemovalsDue(evs(), r.topic, holders, ids[1]).len == 0, "and only hers")
check(retiredAccounts(evs(), r.topic).mapIt(it.account.accountId) == @[acct.accountId], "the room lists it as retired")
check(sweepSteward(rotated.get.rot) == sorted(@[ids[0], ids[1]])[0], "one client of those who stay watches it for late deposits")
# the retired note goes to Alice and Bob only
let carolBefore = latestNote(evs(2), room3CarolKs, r.topic, ck)
r.alice.publishRetired(aliceKs, rotated.get.rot, 7, @[1'u8, 2, 3], 2, @[4'u8], "aa".repeat(32))
pollAll()
check(latestNote(evs(1), bobKs, r.topic, ck).n == 7 and latestNote(evs(1), bobKs, r.topic, ck, kind = "feenote").n == 2,
      "Bob reads the retired note and the swept fee note")
check(latestNote(evs(2), room3CarolKs, r.topic, ck).n == carolBefore.n, "Carol gets neither")
# the successor, disclosed, carries the old create key: each member's key for it is the one they hold
let succState = MsigState(version: 1, zone: zone, createKey: unhexBytes(rot.createKey), epoch: 4,
                          config: now.account.config, consumed: newSeq[byte](32))
let succ = successorAccount(rotated.get.rot, acct, succState)
# disclosed from the room, by any member who stayed, once its first note is there; once only
check(successorDisclosuresDue(evs(0), aliceKs, r.topic).len == 0, "nothing to disclose before the successor's note")
proc noteWith(data: seq[byte]): seq[byte] =
  result = newSeq[byte](16)
  result.add [1'u8, 0, 0, 0]
  result.add program
  let n = uint32(data.len)
  result.add [byte(n and 0xff), byte((n shr 8) and 0xff), byte((n shr 16) and 0xff), byte(n shr 24)]
  result.add data
let succNote = noteWith(encodeMsigState(succState))
for who in rotated.get.rot.members: r.bob.sealNoteTo(bobKs, rot.createKey, 0, succNote, "bb".repeat(32), who)
pollAll()
let dueB = successorDisclosuresDue(evs(1), bobKs, r.topic)
check(dueB.len == 1 and dueB[0].address == rot.successor and dueB[0].config == configJsonOf(succ),
      "Bob's client, not the settler's, discloses the successor once its note is here")
check(successorDisclosuresDue(evs(0), aliceKs, r.topic) == dueB, "Alice's would disclose the same")
check(successorDisclosuresDue(evs(2), room3CarolKs, r.topic).len == 0, "Carol's never")
r.bob.publishAuthored(bobKs, accountDiscloseEvent(dueB[0], ids[1]))
pollAll()
check(successorDisclosuresDue(evs(0), aliceKs, r.topic).len == 0 and successorDisclosuresDue(evs(1), bobKs, r.topic).len == 0,
      "once disclosed, nothing more to do")
let (ok, back, _) = lezMsigAccountOf(Chain, rot.successor, configJsonOf(succ))
check(ok and back.lineage == @[acct.createKey], "the disclosure carries its lineage")
check(bobKs.lezMemberKey(myMsigLabel(bobKs, back)) == bobKs.lezMemberKey(msigLabel(acct.createKey)),
      "Bob's approval key for the successor is the one he already holds")
check(memberIdsNow(evs(), r.topic, back) == @[ids[0], ids[1]], "its members are Alice and Bob")
check(retiredJson(acct, rotated.get.rot, evs())["successorAccount"].getStr() == "lez:local:" & rot.successor,
      "the retired account points at its successor")

if fails > 0:
  echo fails, " failed"
  quit(1)
echo "msig_rotation_test: all passed"
