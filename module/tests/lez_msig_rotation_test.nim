## D19's bytes in Nim (exo-3dc; src/lez/msig.nim), held to tests/vectors/lez-msig/v04-rotation.json,
## which the program's own v0.4 host writes from msig_core
## (programs/lez-msig/lez04/host/src/bin/msig_rotation_vectors04.rs):
##   1. a Rotate proposal decodes to its parts and encodes back to the same bytes; built from its
##      parts, it is the same bytes, the same id and the same approve message, and the program's
##      approval verifies against it;
##   2. the Execute envelope carrying it, and a Sweep envelope, are LEZ's bytes both ways;
##   3. the retired record and the handover a rotation writes decode and encode exactly, and a
##      note holding the retired record reads as retired, never as a state;
##   4. the earlier variants keep their tags: a Rotate is tag 4, a Sweep tag 5, and a short or
##      padded record is refused.

import std/[json, os, options, strutils]
import stint
import ../src/lez/msig

proc hb(s: string): seq[byte] =
  for i in 0 ..< s.len div 2: result.add byte(parseHexInt(s[2*i .. 2*i+1]))
proc fill(x: byte): seq[byte] = (result = newSeq[byte](32); for i in 0 ..< 32: result[i] = x)

var fails = 0
template check(cond: bool, what: string) =
  if cond: echo "  ok   ", what
  else:
    echo "  FAIL ", what
    inc fails

let v = parseJson(readFile(currentSourcePath.parentDir / "vectors" / "lez-msig" / "v04-rotation.json"))
let ck = hb(v["createKey"].getStr())
let ck2 = hb(v["successorCreateKey"].getStr())
let successor = hb(v["successor"].getStr())
let removed = hb(v["removed"].getStr())

echo "1. a Rotate proposal"
let pb = hb(v["proposal"].getStr())
let p = decodeProposal(pb)
check(borsh(p) == pb, "decodes and encodes back to the same bytes")
check(p.action.kind == akRotate and p.action.successorKey == ck2 and p.action.successor == successor,
      "it names the successor's create key and account")
check(p.action.changes.len == 1 and p.action.changes[0].kind == ccRemoveMember and p.action.changes[0].removed == removed,
      "its change removes the member")
check(p.multisig == hb(v["multisig"].getStr()) and p.zone == fill(0x2e) and p.epoch == 4 and p.nonce == 7 and
      p.expiresMs == 1_800_000_000_000'u64, "the account, zone, slot and expiry it commits to (invariant 2)")
let built = MsigProposal(multisig: hb(v["multisig"].getStr()), zone: fill(0x2e), epoch: 4, nonce: 7,
  action: MsigAction(kind: akRotate, successorKey: ck2, successor: successor,
                     changes: @[MsigChange(kind: ccRemoveMember, removed: removed)]),
  expiresMs: 1_800_000_000_000'u64, proposer: p.proposer)
check(borsh(built) == pb, "built from its parts, the same bytes")
check(hexOf(proposalId(built)) == v["proposalId"].getStr(), "the proposal id")
check(hexOf(approveMsg(proposalId(built))) == v["approveMsg"].getStr(), "the approve message")
check(verifySig(p.proposer, approveMsg(proposalId(built)), hb(v["approveSig1"].getStr())),
      "the program's own approval verifies against it")
var other = built
other.action.successor = fill(0x45)
check(proposalId(other) != proposalId(built), "another successor is another proposal")
other = built
other.action.successorKey = fill(0x34)
check(proposalId(other) != proposalId(built), "another create key is another proposal")
let j = proposalJson(p)["action"]
check(j["kind"].getStr() == "rotate" and j["successor"].getStr() == v["successor"].getStr() and
      j["createKey"].getStr() == v["successorCreateKey"].getStr() and j["changes"][0]["change"].getStr() == "remove-member",
      "the card's decode names it a rotation, its successor and its changes")

echo "2. the envelopes"
let eb = hb(v["executeEnvelope"].getStr())
let env = decodePublicEnvelope(eb)
check(env.createKey == ck and env.op.kind == ikExecute and env.op.proposal == p and env.op.approvals.len == 2,
      "the Execute envelope decodes: the create key, the proposal, two approvals")
check(envelopePublic(ck, env.op) == eb, "and encodes back")
check(hexOf(env.op.approvals[0].sig) == v["approveSig1"].getStr(), "carrying the approval")
let sweep = hb(v["sweepEnvelope"].getStr())
check(envelopePublic(ck, MsigInstruction(kind: ikSweep)) == sweep, "a Sweep envelope is LEZ's bytes")
check(decodePublicEnvelope(sweep).op.kind == ikSweep, "and decodes")
check(sweep[^1] == 5'u8 and borsh(MsigInstruction(kind: ikSweep)) == @[5'u8], "a Sweep is instruction tag 5, with nothing after it")

echo "3. the retired record and the handover"
let rb = hb(v["retired"].getStr())
let rt = decodeRetired(rb)
check(rt.createKey == ck and rt.epoch == 5 and rt.successor == successor, "the retired record: its create key, the new epoch, the successor")
check(borsh(rt) == rb and rb[0] == RetiredMark, "encodes back, its first byte the mark")
let hb0 = hb(v["handover"].getStr())
let h = decodeHandover(hb0)
check(h.to == successor and h.state.createKey == ck2 and h.state.epoch == 5, "the handover: to the successor, its create key, the epoch moved on")
check(h.state.config.members.len == 2 and memberOf(h.state.config, removed).isNone and h.state.config.threshold == 2,
      "the state without the removed member, the threshold kept")
check(h.state.queue.len == 0 and not h.state.nonceFree(7) and h.state.nonceBase == 8,
      "an empty queue; the nonce window carried over, the rotation's own nonce spent")
check(borsh(h) == hb0, "encodes back")
# a note holding each record, as the prover returns it (lee_core Account borsh)
proc noteWith(program, data: seq[byte]): seq[byte] =
  result = newSeq[byte](16)                           # nonce
  result.add [1'u8, 0, 0, 0]
  result.add program
  let n = uint32(data.len)
  result.add [byte(n and 0xff), byte((n shr 8) and 0xff), byte((n shr 16) and 0xff), byte(n shr 24)]
  result.add data
let prog = hb(v["program"].getStr())
let retiredNote = decodeNote(noteWith(prog, rb))
check(noteRetired(retiredNote, prog).isSome and noteState(retiredNote, prog).isNone,
      "a retired note reads as retired, never as a state")
let activeNote = decodeNote(noteWith(prog, encodeMsigState(h.state)))
check(noteState(activeNote, prog).isSome and noteRetired(activeNote, prog).isNone, "an active note reads as its state")

echo "4. the earlier tags"
check(pb[32 + 32 + 8 + 8] == 4'u8, "Rotate is action tag 4")
proc refused(f: proc()): bool =
  try: f(); false
  except MsigDecodeError: true
check(refused(proc() = discard decodeRetired(rb[0 ..< rb.len - 1])), "a short retired record is refused")
check(refused(proc() = discard decodeRetired(rb & @[0'u8])), "a padded one too")
var notMark = rb
notMark[0] = 1
check(refused(proc() = discard decodeRetired(notMark)), "a state's first byte is not a retired record")
check(refused(proc() = discard decodeHandover(hb0 & @[0'u8])), "a padded handover is refused")
check(refused(proc() = discard decodeInstruction(@[6'u8])), "an unknown instruction tag is refused")

if fails > 0:
  echo fails, " failed"
  quit(1)
echo "lez_msig_rotation_test: all passed"
