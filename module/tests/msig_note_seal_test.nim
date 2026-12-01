## A private lez-msig's note events, as a room member outside the multisig and a store node
## see them (exo-421c; docs/design/lez-msig-guarantees.md C1, C9). After each private
## transaction the settler seals the new note to every member. Alice and Bob share a private
## 2-of-2; Carol is in the room but not in the multisig.
##   1. the transaction's hash and the deposits' cursor travel inside the seal: the published
##      event names neither in clear, and Carol, holding the room's key, finds neither in it;
##      Bob, whom it is sealed to, reads the note, the hash and the cursor exactly;
##   2. a note event in the form before it (hash and cursor in clear beside a seal of the note
##      alone) is still read: the room log is append-only;
##   3. what is sealed is one size whatever the note: the largest state the program allows fits
##      it, and a note too large for it is padded to the next multiple, never cut;
##   4. every note and fee-note frame on the topic is one length, whatever the note, its number,
##      its kind or who sent it, and the frames still open; other frames are not padded.
## Needs libsodium + the secp closure.

import std/[json, options, sequtils, strutils]
import stint
import ../src/crypto/keystore
import ../src/crypto/curve25519
import ../src/log/log
import ../src/lez/msig
import ../src/transport/transport
import ../src/coordination/session
import ../src/coordination/authorship
import ../src/coordination/msig_room
import ./probes/live_room

proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)
proc hx(b: openArray[byte]): string = hexOf(b)

const Chain = "lez:local"
let ids = @[Keystore(aliceKs), Keystore(bobKs), Keystore(room3CarolKs)].mapIt(hx(it.encIdentity().toBytes()))
var r = newRoom3("/muster/1/msig-note-seal/proto")
let sessions = @[r.alice, r.bob, r.carol]
proc pollAll() = (for s in sessions: s.poll())
proc evs(i: int): seq[Event] = (pollAll(); sessions[i].roomEvents())

let ck = r.alice.msigOpen(aliceKs, Chain, fill(0x11), fill(0x2e),
                          @[(ids[0], RoleAll, 1'u16), (ids[1], RoleAll, 1'u16)], 2, 0, true, true)
pollAll()
r.alice.msigJoin(aliceKs, ck)
r.bob.msigJoin(bobKs, ck)
let c = ceremonyOf(evs(0), r.topic, ck).get
doAssert c.ready and c.private

proc u32le(b: var seq[byte], x: int) = (for i in 0 ..< 4: b.add byte((x shr (8 * i)) and 0xff))
proc noteOf(state: seq[byte], balance = 5000): seq[byte] =
  ## lee_core's Account, borsh: a u128 nonce, then the shards by program id, ascending: the
  ## native balance (program 0) and the multisig's state.
  result = newSeq[byte](16)
  result[0] = 7
  result.u32le(2)
  result.add newSeq[byte](32)
  result.u32le(16)
  var bal = newSeq[byte](16)
  bal[0] = byte(balance and 0xff); bal[1] = byte(balance shr 8)
  result.add bal
  result.add fill(0x11)
  result.u32le(state.len)
  result.add state

proc smallState(): MsigState =
  MsigState(version: 1, zone: fill(0x2e), createKey: fill(0x22), epoch: 0,
            config: MsigConfig(members: @[MsigMember(key: fill(1), roles: RoleAll, weight: 1),
                                          MsigMember(key: fill(2), roles: RoleAll, weight: 1)],
                               threshold: 2, openExecution: true, actions: ActAll),
            consumed: newSeq[byte](32))

proc largestState(): MsigState =
  ## Everything at the program's limits (core types.rs): 32 members, 16 targets, 8 limits of 32
  ## signers, a usage row per limit, 16 queued.
  result = smallState()
  result.config.members = @[]
  for i in 0 ..< 32: result.config.members.add MsigMember(key: fill(byte(i + 1)), roles: RoleAll, weight: 1)
  for i in 0 ..< 16: result.config.targets.add fill(byte(0x80 + i))
  for l in 0 ..< 8:
    result.config.limits.add MsigLimit(id: uint32(l), signers: result.config.members.mapIt(it.key), threshold: 32,
                                       amount: high(UInt128), periodMs: high(uint64))
    result.usage.add MsigUsage(id: uint32(l), period: high(uint64), used: high(UInt128))
  for q in 0 ..< 16:
    result.queue.add MsigQueued(nonce: high(uint64), proposalId: fill(0xee), etaMs: high(uint64), expiresMs: high(uint64))

let hash = "9f".repeat(32)
let cursor = "{\"block\":123456,\"index\":7}"
let small = noteOf(encodeMsigState(smallState()))
doAssert noteState(decodeNote(small), fill(0x11)).isSome, "the fixture is a note the client reads"

# ── 1. the hash and the cursor inside the seal ─────────────────────────────────
block:
  r.alice.publishNote(aliceKs, c, 3, small, hash, cursor = cursor)
  let mine = evs(2).filterIt(it.key.startsWith("lmsig/" & ck & "/note/3/"))
  doAssert mine.len == 2, "one note event per member"
  for e in mine:
    let j = parseJson(e.value)
    doAssert not j.hasKey("hash") and not j.hasKey("cursor"), "nothing beside the seal: " & $toSeq(j.keys)
    doAssert hash notin e.value and "9f9f9f9f" notin e.value, "the transaction's hash is not in the event"
    doAssert "123456" notin e.value, "nor the cursor"
    doAssert authorVerified(r.topic, e), "still author-signed"
  # Carol holds the room's key and reads every event, but no note is sealed to her
  doAssert not latestNote(evs(2), room3CarolKs, r.topic, ck).found
  let b = latestNote(evs(1), bobKs, r.topic, ck)
  doAssert b.found and b.n == 3 and b.note == small and b.hash == hash and b.cursor == cursor,
    "Bob reads the note, the hash and the cursor exactly"
  let f = latestNote(evs(0), aliceKs, r.topic, ck)
  doAssert f.found and f.hash == hash
echo "1. the hash and the cursor are sealed with the note: the room event names neither, its member reads both OK"

# ── 2. the form before it is still read ────────────────────────────────────────
block:
  # what sealNoteTo published before exo-421c: hash and cursor in clear, the note sealed alone
  let legacy = %*{"author": ids[0], "hash": "0xold", "cursor": "c-old",
                  "sealed": hx(sealTo(bobKs.encIdentity().x, noteOf(encodeMsigState(smallState()), 4000)))}
  r.alice.publishAuthored(aliceKs, Event(key: "lmsig/" & ck & "/note/4/" & ids[1], value: $legacy))
  let b = latestNote(evs(1), bobKs, r.topic, ck)
  doAssert b.found and b.n == 4 and b.hash == "0xold" and b.cursor == "c-old" and
           noteBalance(decodeNote(b.note)) == 4000.u128, "an old-form note reads as it always did"
  # and a new-form note after it is the newest
  r.alice.publishNote(aliceKs, c, 5, small, hash)
  let b5 = latestNote(evs(1), bobKs, r.topic, ck)
  doAssert b5.n == 5 and b5.hash == hash and b5.cursor == ""
echo "2. a note event from before still reads, hash and cursor included OK"

# ── 3. one sealed size ─────────────────────────────────────────────────────────
block:
  let big = noteOf(encodeMsigState(largestState()))
  doAssert noteState(decodeNote(big), fill(0x11)).get.config.limits.len == 8
  doAssert big.len > 11_000, "the largest state is about 11.5 KB: " & $big.len
  for n in [newSeq[byte](0), small, big]:
    for h in ["", hash, "0x" & "ab".repeat(32)]:
      let p = notePlain(n, h, cursor)
      doAssert p.len == NoteSealBytes, "one size: " & $p.len & " for a " & $n.len & "-byte note"
      let o = openNotePlain(p)
      doAssert o.note == n and o.hash == h and o.cursor == cursor
  let huge = newSeq[byte](NoteSealBytes + 1)
  let hp = notePlain(huge, hash, "")
  doAssert hp.len == 2 * NoteSealBytes and openNotePlain(hp).note == huge, "larger: the next multiple, never cut"
  var raised = false
  try: discard openNotePlain(notePlain(small, hash, cursor)[0 ..< 20])
  except ValueError: raised = true
  doAssert raised, "a truncated seal does not read"
echo "3. what is sealed is one size: the largest state fits, a larger note pads to the next multiple OK"

# ── 4. one frame length on the wire ────────────────────────────────────────────
block:
  let big = noteOf(encodeMsigState(largestState()))
  r.bob.publishNote(bobKs, c, 6, big, hash, cursor = cursor)
  r.bob.publishNote(bobKs, c, 12345, small, "", kind = "feenote")
  r.alice.publishNote(aliceKs, c, 7, newSeq[byte](80), hash, kind = "feenote")
  r.carol.publish(Event(key: "msg/carol", value: "a message"))
  pollAll()
  doAssert framePadOf("lmsig/" & ck & "/note/6/" & ids[0]) == NoteFrameBytes
  doAssert framePadOf("lmsig/" & ck & "/feenote/6/" & ids[0]) == NoteFrameBytes
  doAssert framePadOf("lmsig/" & ck & "/gms/" & ids[0]) == 0 and framePadOf("msg/x") == 0
  let frames = newLocalTransport(r.net).storeQuery(r.topic).mapIt(it.payload)
  # the data frames that carry a note: as many as the room's note events, every one the same
  # length; that length is no other data frame's
  let noteEvents = evs(0).filterIt(framePadOf(it.key) > 0).len
  doAssert noteEvents == 11, "note events published: " & $noteEvents
  let data = frames.filterIt(it.len > 0 and it[0] == 0x00'u8).mapIt(it.len)
  let padded = data.filterIt(it > NoteFrameBytes)
  doAssert padded.len == noteEvents, "one padded frame per note event: " & $padded.len
  doAssert padded.allIt(it == padded[0]), "every note and fee-note frame is one length: " & $padded.deduplicate()
  doAssert padded[0] - NoteFrameBytes < 256, "the envelope adds only its fixed overhead: " & $padded[0]
  let other = data.filterIt(it <= NoteFrameBytes)
  doAssert other.len > 0 and other.deduplicate().len > 1, "other frames are not padded: " & $other.deduplicate()
  # and the padded frames still open: Bob reads the large note and both fee notes
  let b = latestNote(evs(1), bobKs, r.topic, ck)
  doAssert b.n == 6 and b.note == big
  let fb = latestNote(evs(1), bobKs, r.topic, ck, kind = "feenote")
  doAssert fb.n == 12345 and fb.note == small
  let fa = latestNote(evs(0), aliceKs, r.topic, ck, kind = "feenote")
  doAssert fa.n == 12345
echo "4. every note and fee-note frame is one length (", NoteFrameBytes, " B inside the seal), whatever it carries, and opens OK"

echo "msig_note_seal_test: all OK"
