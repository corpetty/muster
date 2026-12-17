## exo-5a52: a member added to a lez-msig who joined the ROOM after the multisig was made.
## Its record (the ceremony, the disclosure, the members' key proofs) is sealed in epochs before
## theirs (F-16), so before this fix they saw no multisig even once the program held them.
## Alice and Bob make a private 2-of-2 in epoch 0; Carol joins the room in epoch 1, shares an
## account, and Bob adds her:
##   1. before: Carol's view has no ceremony and no account; Bob's client owes her the record,
##      Alice's does not (the add's proposer sends it);
##   2. Bob's client re-sends it: each event exactly as the room holds it, still signed by its
##      own author, under the current key; afterwards Carol reads the ceremony, the account at
##      its config now (2 of 3, her key in it), opens the group secret Bob sealed her and the
##      newest note;
##   3. what was sent: the config change and the open payment, not the finished one; nothing
##      sealed to another member; and Carol still reads nothing else of epoch 0 (Alice's chat
##      message) — invariant 7 holds, the record is a member's deliberate disclosure;
##   4. once: the record is not owed again.
## Needs the secp closure + libsodium.

import std/[json, options, sequtils, strutils]
import stint
import ../src/crypto/keystore
import ../src/crypto/curve25519
import ../src/crypto/epoch_crypto
import ../src/transport/transport
import ../src/log/log
import ../src/drivers/lez_msig
import ../src/lez/msig
import ../src/coordination/session
import ../src/coordination/intent_events
import ../src/coordination/accounts
import ../src/coordination/authorship
import ../src/coordination/member_accounts
import ../src/coordination/msig_room
import ../src/coordination/msig_members
import ./probes/live_room

proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)
proc hx(b: openArray[byte]): string = hexOf(b)
proc unhexBytes(h: string): seq[byte] =
  for i in 0 ..< h.len div 2: result.add byte(parseHexInt(h[2*i .. 2*i+1]))
proc msigKey(ks: Keystore, ck: string): seq[byte] = ks.lezMemberKey(msigLabel(unhexBytes(ck)))

const Chain = "lez:local"
let program = fill(0x11)
let zone = fill(0x2e)
let ids = @[Keystore(aliceKs), Keystore(bobKs), Keystore(room3CarolKs)].mapIt(hx(it.encIdentity().toBytes()))

let r = newRoom("/muster/1/msig-late-join/proto")
let carol = newCoordinationSession(newLocalTransport(r.net), newEpochJoiner(room3CarolKs), r.topic)
var ss = @[r.alice, r.bob]
proc ev(s: CoordinationSession): seq[Event] =
  for x in ss: x.poll()
  s.roomEvents()

# epoch 0: Alice and Bob make a private 2-of-2, Alice discloses it, the first note lands, Alice
# chats, and a payment is proposed and finished
let ck = r.alice.msigOpen(aliceKs, Chain, program, zone,
                          @[(ids[0], RoleAll, 1'u16), (ids[1], RoleAll, 1'u16)], 2, 0, true, private = true)
discard ev(r.alice)
r.alice.msigJoin(aliceKs, ck)
r.bob.msigJoin(bobKs, ck)
let c = ceremonyOf(ev(r.alice), r.topic, ck).get
doAssert c.ready
let address = fill(0x33)
let a = LezMsigAccount(chain: Chain, program: program, createKey: unhexBytes(ck), zone: zone, address: address,
                       accountId: Chain & ":" & hx(address), epoch: 0, config: configOf(c), private: true)
r.alice.publishAuthored(aliceKs, accountDiscloseEvent(RoomAccount(family: LezMsigFamily, chain: Chain,
  address: hx(address), label: "private", signers: a.config.members.mapIt(hx(it.key)), threshold: 2,
  config: configJsonOf(a)), ids[0]))
r.alice.publishNote(aliceKs, c, 0, @[byte 1, 2, 3], "0xcreate")
let gms = groupSecretOf(ev(r.alice), aliceKs, r.topic, ck).get
let (_, chat) = newMessageEvent(ids[0], 1, "before Carol", 1)
r.alice.publishAuthored(aliceKs, chat)
var nonce = 100'u64
proc pay(amount: int): string =
  inc nonce
  let p = MsigProposal(multisig: address, zone: zone, epoch: 0, nonce: nonce,
                       action: MsigAction(kind: akTransfer, to: fill(0x0e), amount: amount.u128),
                       expiresMs: 9_000_000_000_000'u64, proposer: msigKey(aliceKs, ck))
  result = "0x" & hx(proposalId(p))
  r.alice.publish(proposeEvent(result, lezMsigEffect(p)))
let paid = pay(5)
r.alice.publish(finalEvent(paid))
discard ev(r.alice)

# epoch 1: Carol joins the room and shares an account; Bob adds her, and a payment is still open
ss.add carol
doAssert carol.requestJoin(room3CarolKs.joinRequestFor(r.topic, high(uint64)))
r.alice.admitAs(aliceKs, room3CarolKs.encIdentity())
discard ev(carol)
let shared = discloseAccount(carol, room3CarolKs, "lez-account/0", Chain)
discard ev(r.bob)
inc nonce
let addP = MsigProposal(multisig: address, zone: zone, epoch: 0, nonce: nonce,
                       action: MsigAction(kind: akConfig, changes: @[
                         MsigChange(kind: ccAddMember, member: MsigMember(key: shared.key, roles: RoleAll, weight: 1))]),
                       expiresMs: 9_000_000_000_000'u64, proposer: msigKey(bobKs, ck))
let addId = "0x" & hx(proposalId(addP))
r.bob.publish(proposeEvent(addId, lezMsigEffect(addP)))
r.bob.publishAuthored(bobKs, proposerEvent(addId, ids[1]))
r.bob.publish(finalEvent(addId))
let pending = pay(7)   # sealed in epoch 1, so Carol reads it anyway; the record must not depend on that
discard ev(r.bob)

# ── 1. before ──────────────────────────────────────────────────────────────────
block:
  doAssert ceremonyOf(ev(carol), r.topic, ck).isNone, "Carol holds no epoch-0 record"
  doAssert not reduceAccounts(ev(carol)).anyIt(it.address.toLowerAscii() == hx(address))
  doAssert memberIdsNow(ev(r.bob), r.topic, a) == @[ids[0], ids[1], ids[2]], "the program holds her"
  doAssert msigContextDue(ev(r.bob), r.topic, a, ids[1]) == @[ids[2]], "the add's proposer owes her the record"
  doAssert msigContextDue(ev(r.alice), r.topic, a, ids[0]).len == 0
  echo "1. before: Carol sees no multisig; Bob's client owes her its record OK"

# ── 2. Bob's client re-sends it ────────────────────────────────────────────────
block:
  let held = ev(r.bob)
  let sent = msigContext(held, r.topic, a)
  for e in sent:
    doAssert r.bob.log.find(eventId(e)).found, "only events the room already holds"
  doAssert r.bob.shareMsigContext(bobKs, held, r.topic, a, ids[2]) == sent.len
  let now = memberIdsNow(ev(r.bob), r.topic, a)
  r.bob.sealGroupSecretTo(bobKs, ck, groupSecretOf(ev(r.bob), bobKs, r.topic, ck).get, ids[2])
  discard r.bob.sealLatestNotesTo(ev(r.bob), bobKs, r.topic, ck, now, ids[2])
  let mine = ev(carol)
  let cc = ceremonyOf(mine, r.topic, ck)
  doAssert cc.isSome and cc.get.ready and cc.get.private, "Carol reads the ceremony"
  let (found, ra) = findAccount(reconcileLezMsig(mine, reduceAccounts(mine)), a.accountId)
  doAssert found, "Carol sees the account"
  doAssert ra.threshold == 2 and ra.signers.len == 3 and hx(shared.key) in ra.signers, "at its config now"
  doAssert memberIdsNow(mine, r.topic, a) == now, "she reads the members as Bob does"
  doAssert groupSecretOf(mine, room3CarolKs, r.topic, ck, now).get == gms, "she opens the group secret"
  doAssert latestNote(mine, room3CarolKs, r.topic, ck, now).found, "and the newest note"
  # each re-sent event authentic for her: signed by its own author, who is in the room now
  for e in sent:
    doAssert mine.anyIt(eventId(it) == eventId(e)), "re-sent: " & e.key
  echo "2. the record re-sent unchanged: Carol reads the ceremony, the account at 2 of 3, the secret and the note OK"

# ── 3. what was sent, and what was not ─────────────────────────────────────────
block:
  let keys = msigContext(ev(r.bob), r.topic, a).mapIt(it.key)
  doAssert ("intent/" & addId & "/propose") in keys and ("intent/" & addId & "/final") in keys, "the config change"
  doAssert ("intent/" & pending & "/propose") in keys, "the open payment"
  doAssert not keys.anyIt(it.startsWith("intent/" & paid)), "not the finished payment"
  doAssert not keys.anyIt(it.contains("/gms/") or it.contains("/note/") or it.contains("/feenote/")),
    "nothing sealed to another member"
  let mine = ev(carol)
  doAssert not mine.anyIt(it.key == chat.key), "Carol still reads nothing else of epoch 0 (F-16)"
  doAssert not mine.anyIt(it.key == "intent/" & paid & "/propose")
  echo "3. sent: the record, the config change, the open payment; not the finished one, no one else's seal, no chat OK"

# ── 4. once ────────────────────────────────────────────────────────────────────
block:
  doAssert msigContextDue(ev(r.bob), r.topic, a, ids[1]).len == 0, "once"
  doAssert msigContextDue(ev(carol), r.topic, a, ids[1]).len == 0, "as every member reads it"
  echo "4. sent once OK"

echo "msig_late_join_test: all OK"
