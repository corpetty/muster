## CoordinationSession — the multi-instance seam where the three P3 layers meet.
##
## Each coordination event is **sealed to the room** (ConversationCrypto) and
## **published on the conversation's content topic** (Transport); inbound
## envelopes are opened and **ingested into the local log**. State is always
## reduce(log), so two instances that see the same events converge to the same
## stateDigest (invariant 4) regardless of delivery order or duplication
## (R-2/R-3). The payload is opaque to the transport (it carries bytes) and to the
## core (it reduces a log); only members holding the epoch key can open it, and a
## member who joined a later epoch cannot open earlier envelopes (F-16).
##
## This is the join point: swap LocalTransport→delivery for a real network, or
## EpochCrypto→native chat, and this layer is unchanged (both are interfaces).

import std/[json, sequtils, sets, tables, times]
from std/strutils import split
import ../transport/transport
import ../crypto/conversation
import ../crypto/binding
import ../crypto/join_request
import ../crypto/sodium   # randomBytes: a beacon request's nonce
import ../log/log
import ./intents   # membershipEvent (the admit as a log entry)
export log, binding, join_request

type
  CoordinationSession* = ref object
    transport: Transport
    crypto: ConversationCrypto
    topic: string
    log*: Log
    pending: seq[JoinRequest]    ## join requests seen but not yet admitted (each names an encryption identity; no authority)
    invites: seq[seq[byte]]      ## invite frames seen on this (inbox) topic — opaque, sealed to the owner; the module opens them
    beacons: seq[seq[byte]]      ## join keys other rooms on this topic announced, most recent last (at most MaxBeacons)
    lastBeacon: seq[byte]        ## the join key we last announced
    lastBeaconAt: float          ## when (epoch seconds) — answers to beacon requests are rate-limited
    answered: HashSet[string]    ## beacon-request nonces already answered (a store catchup window re-delivers them)
    sealedIn*: Table[string, int] ## event id → the earliest epoch whose key opened (or sealed) it here; log + keys, never position (exo-dde)
    authorChecked*: Table[string, bool]  ## exo-f76: event id → its author signature verifies (authorship.nim). A pure function of (topic, event), so safe to cache
    afterChecked*: Table[string, bool]   ## C5: (event id, afterSig, after) → the author signed that `after` (authorship.afterVerified); pure, so safe to cache
    journal: proc(frame: seq[byte]) {.gcsafe.}  ## exo-dcc.14: every frame accepted or sent, for the member's own copy (room_journal.nim)
    inbox: bool                  ## an inbox topic: only invites are taken here (exo-5b5)

# Every frame on the topic carries a 1-byte kind, so the membership handshake
# shares the topic with data without either misreading the other.
#
# What a store node — or anyone subscribed to the topic — reads (exo-661.7, FS-7/FS-9):
# the topic, when each frame was published, its size, and this kind byte. So it learns
# THAT someone asked to join, that an admit happened and how many members received the
# new key (one grant each), and when the room's join key changed. It never learns WHO:
# no frame carries a member identity, address, binding or epoch number in the clear.
const
  FrameData = 0x00'u8          ## body = epoch-sealed event envelope (no epoch number in the clear)
  FrameJoinRequest = 0x01'u8   ## body = a JoinRequest (the asker's encryption identity, self-signed for this room), sealed to a room's join key (a beacon) — no authority, no secp key (exo-a87)
  FrameControl = 0x02'u8       ## body = an opaque membership control frame (a grant, sealed whole to one member)
  FrameInvite = 0x03'u8        ## body = a sealed-box invite to THIS topic's owner (an inbox drop). Not epoch-sealed, so it needs no shared membership — anyone may drop, only the owner opens (sealed to their X25519).
  FrameBeacon = 0x04'u8        ## body = a room's current join key (32 bytes, derived from its epoch key; names no member)
  FrameBeaconRequest = 0x05'u8 ## body = a random 16-byte nonce: a would-be joiner has no join key to seal its request to yet
  MaxBeacons = 8               ## join keys a would-be joiner keeps (and seals each request to)
  BeaconMinInterval = 2.0      ## seconds between answers to beacon requests, per session, for an unchanged key
  BeaconNonceBytes = 16        ## a beacon request's nonce, exactly
  MaxAnswered = 4096           ## beacon-request nonces remembered (then forgotten wholesale)
  MaxInvites = 256             ## invite frames held for the module to open
  MaxPending = 64              ## join requests waiting for a member's decision

proc toBytes(s: string): seq[byte] = (for c in s: result.add byte(c))
proc toStr(b: openArray[byte]): string = (for x in b: result.add char(x))
proc hexOf(b: openArray[byte]): string =
  const d = "0123456789abcdef"
  for x in b: result.add d[int(x shr 4)]; result.add d[int(x and 0x0f)]

# ── padded frame classes (exo-421c) ─────────────────────────────────────────────
# A frame's size is all a store node reads of it besides its timing. For most events that
# says little; for a private lez-msig's note frames it said what they carry and how the
# multisig's state grew (a member added, a limit, the queue). So a frame of a padded class is
# padded to that class's one fixed size, inside the seal, before it is sealed: every note and
# fee-note frame has the same length. The padding is transport framing, like the JSON: it is
# not in the event, its id or its signatures, and a client that predates it ignores the field.
const
  NoteFrameBytes* = 26 * 1024
    ## a lez-msig note or fee-note frame's plaintext envelope: its event's value is already a
    ## fixed size (msig_room.NoteSealBytes, sealed), so this covers its key, its signatures and
    ## `after`, which names at most log.MaxHeads (8) heads; a note event names no `parents`. So
    ## every note frame is this size (msig_note_seal_test §7) unless its note outgrows the largest
    ## state the program allows (a shard another program wrote to the vault), which rounds up
    ## to the next multiple

proc framePadOf*(key: string): int =
  ## The fixed size a frame carrying an event with this key is padded to; 0: not padded.
  ##   lmsig/<ck>/note/<n>/<who>, lmsig/<ck>/feenote/<n>/<who>   NoteFrameBytes
  let p = key.split('/')
  if p.len == 5 and p[0] == "lmsig" and p[2] in ["note", "feenote"]: NoteFrameBytes else: 0

proc encodeEvent(e: Event): seq[byte] =
  ## Wire form of an event, inside the sealed envelope. JSON is fine here — the
  ## bytes are encrypted, and the event's canonical identity (content address) is
  ## recomputed on ingest, so this is transport framing, not the signed form. A padded
  ## class (framePadOf) is padded to its fixed size with a "pad" field decodeEvent ignores.
  var ps = newJArray()
  for p in e.parents: ps.add %p
  var j = %*{"parents": ps, "key": e.key, "value": e.value}
  if e.after.len > 0:
    # only when present: a client from before causal order ignores the field, and the id
    # never covers it (docs/design/causal-parents.md §3.3)
    var af = newJArray()
    for a in e.after: af.add %a
    j["after"] = af
  if e.afterSig.len > 0: j["afterSig"] = %e.afterSig
  let size = framePadOf(e.key)
  if size > 0:
    const PadField = 9                    # `,"pad":""`, compact JSON
    let bare = len($j) + PadField
    var target = size
    while target < bare: target += size   # larger than the class: the next multiple, never cut
    var pad = newString(target - bare)
    for i in 0 ..< pad.len: pad[i] = ' '
    j["pad"] = %pad
  toBytes($j)

proc decodeEvent(b: seq[byte]): Event =
  let j = parseJson(toStr(b))
  result.key = j["key"].getStr()
  result.value = j["value"].getStr()
  if j.hasKey("parents") and j["parents"].kind == JArray:
    for p in j["parents"]: result.parents.add p.getStr()
  if j.hasKey("after") and j["after"].kind == JArray:
    for a in j["after"]: result.after.add a.getStr()
  if j.hasKey("afterSig") and j["afterSig"].kind == JString: result.afterSig = j["afterSig"].getStr()

proc announceBeacon*(s: CoordinationSession) =
  ## Announce the room's current join key, so someone who knows only the topic can ask
  ## to join without saying who they are in the clear. A changed key is announced at
  ## once; the same key at most every BeaconMinInterval (it answers beacon requests,
  ## and a request flood must not become a reply flood). Nothing when we hold no key.
  let b = s.crypto.joinBeacon()
  if b.len == 0: return
  let now = epochTime()
  if b == s.lastBeacon and now - s.lastBeaconAt < BeaconMinInterval: return
  s.lastBeacon = b
  s.lastBeaconAt = now
  discard s.transport.publish(s.topic, @[FrameBeacon] & b)

proc ingestEnvelope(s: CoordinationSession, env: IncomingMessage) =
  ## Route a frame by its kind byte. A raise — we can't decrypt (not a member, or a
  ## later-epoch envelope we hold no key for, F-16), a control frame not addressed
  ## to us, or malformed bytes — is swallowed: the frame simply isn't ours to act on.
  if env.payload.len == 0: return
  let kind = env.payload[0]
  let body = env.payload[1 .. ^1]
  if s.inbox and kind != FrameInvite: return     # an inbox is a drop box, nothing else (exo-5b5)
  try:
    case kind
    of FrameData:
      # the sender signed it, for this room and the epoch whose key opened it, and was a
      # member of that epoch (EpochCrypto.openedEpoch raises otherwise, exo-3b3)
      let (ep, plain) = s.crypto.openedEpoch(body)
      let ev = decodeEvent(plain)
      s.log.ingest(ev)
      let id = eventId(ev)
      if ep >= 0 and (id notin s.sealedIn or ep < s.sealedIn[id]): s.sealedIn[id] = ep
      # the member's own copy keeps what was accepted, never what merely arrived (exo-5b5)
      if s.journal != nil: s.journal(env.payload)
    of FrameJoinRequest:
      # sealed to a join key; only a member opens it. A request for another room, expired,
      # or not signed by the identity it names is dropped here: nobody asks in another's name
      let r = decodeJoinRequest(s.crypto.openJoinRequest(body))
      if not joinRequestValid(r, s.topic, uint64(epochTime())): return
      let m = r.enc
      if m notin s.crypto.members() and not s.pending.anyIt(it.enc == m):
        s.pending.add r
        if s.pending.len > MaxPending: s.pending.delete(0)
    of FrameControl:
      # a grant; ours to open or not, and taken only if signed by a member it may come
      # from (EpochCrypto.ingestControl, exo-3b3) — journaled only then
      if s.crypto.ingestControl(body) and s.journal != nil: s.journal(env.payload)
    of FrameInvite:
      if body notin s.invites:
        s.invites.add body                     # opaque here; the module sealOpens it with its keystore
        if s.invites.len > MaxInvites: s.invites.delete(0)
    of FrameBeacon:
      if body.len == 32 and not s.crypto.ownsBeacon(body):
        s.beacons = s.beacons.filterIt(it != body) & @[body]
        if s.beacons.len > MaxBeacons: s.beacons = s.beacons[^MaxBeacons .. ^1]
    of FrameBeaconRequest:
      if body.len != BeaconNonceBytes: return
      let nonce = toStr(body)
      if nonce notin s.answered:
        if s.answered.len >= MaxAnswered: s.answered.clear()
        s.answered.incl nonce
        s.announceBeacon()
    else: discard
  except CatchableError:
    discard

proc newCoordinationSession*(transport: Transport, crypto: ConversationCrypto,
                             topic: string): CoordinationSession =
  result = CoordinationSession(transport: transport, crypto: crypto, topic: topic)
  crypto.bindRoom(topic)
  let self = result
  transport.subscribe(topic, proc (m: IncomingMessage) {.gcsafe.} =
    {.cast(gcsafe).}:                 # crypto.open uses secp's global context
      self.ingestEnvelope(m))

proc setJournal*(s: CoordinationSession, journal: proc(frame: seq[byte]) {.gcsafe.}) =
  ## Keep a copy of every frame this session sees or sends (exo-dcc.14): the hosted module
  ## hands it to the room's journal, which keeps the data and grant frames.
  s.journal = journal

proc replay*(s: CoordinationSession, frames: seq[seq[byte]]) =
  ## Rebuild from the member's own copy (exo-dcc.14): each frame through the same ingest a
  ## frame from the network takes — grants first (room_journal.replayOrder), so every
  ## epoch's data opens. Idempotent: the log dedups. Each frame was accepted when it
  ## arrived (only accepted frames are kept), so the checks that depend on WHEN it arrives
  ## — the removal grace, a first grant being expected — are not asked again; its
  ## signatures are.
  s.crypto.setReplaying(true)
  try:
    for f in frames: s.ingestEnvelope(IncomingMessage(contentTopic: s.topic, payload: f))
  finally:
    s.crypto.setReplaying(false)

proc markInbox*(s: CoordinationSession) =
  ## This session is an identity's inbox (exo-5b5): it takes invites and nothing else — no
  ## grant, so nobody can give it a key and make it answer beacon requests (a presence
  ## signal), no data, no join requests.
  s.inbox = true
  s.crypto.refuseGrants()

proc expectInviteFrom*(s: CoordinationSession, inviter: Member) =
  ## We were invited here by `inviter`: their grant is the one to take (exo-3b3).
  s.crypto.expectGrant(@[inviter])

proc expectAnyGrant*(s: CoordinationSession) =
  ## We re-entered a room we joined before and hold no copy of it: take the grant the
  ## store still holds, from whichever member admitted us (as before the copy existed).
  s.crypto.expectGrant()

proc crypto*(s: CoordinationSession): ConversationCrypto = s.crypto
  ## The room's crypto seam (tests reach the keys a member holds through it).

proc topic*(s: CoordinationSession): string = s.topic
  ## The room's content topic — what an author signature binds to (authorship.nim).

proc publish*(s: CoordinationSession, ev: Event) =
  ## Record locally, then broadcast the sealed event to the room. A new event names the
  ## log's heads in `after` (what this member had seen; never part of the id, never read
  ## by a fold). An event the log already holds — a re-announce, a second submit — is
  ## re-sealed as the stored copy, so it carries its original order, not a fresh one
  ## (docs/design/causal-parents.md §3.2).
  var e = ev
  let id = eventId(e)
  let held = s.log.find(id)
  if held.found: e = held.event
  elif e.after.len == 0: e.after = s.log.heads()
  s.log.ingest(e)
  let ep = (try: s.crypto.epoch() except CatchableError: -1)
  if ep >= 0 and (id notin s.sealedIn or ep < s.sealedIn[id]): s.sealedIn[id] = ep
  let frame = @[FrameData] & s.crypto.seal(encodeEvent(e))
  if s.journal != nil: s.journal(frame)
  discard s.transport.publish(s.topic, frame)

# ── membership handshake ───────────────────────────────────────────────────────

proc sendInvite*(s: CoordinationSession, sealed: seq[byte]) =
  ## Drop a sealed invite into this (inbox) topic. The bytes are already sealed to the
  ## inbox owner's X25519 by the caller, so no shared epoch is needed — this is a
  ## broadcast drop-box, not a room. The store retains it so an offline owner catches up.
  discard s.transport.publish(s.topic, @[FrameInvite] & sealed)

proc receivedInvites*(s: CoordinationSession): seq[seq[byte]] = s.invites
  ## The raw sealed invite frames seen on this topic — the module opens them with its
  ## keystore (only the owner can); malformed / not-for-us ones simply won't open.

proc catchUp*(s: CoordinationSession)

proc requestJoin*(s: CoordinationSession, request: JoinRequest): bool {.discardable.} =
  ## Ask to be admitted: send our join request, sealed to each join key the room has
  ## announced, so only its members can read who is asking (FS-7) — the store node sees
  ## that someone asked, not who. The request names our encryption identity and is signed
  ## by it, so a member can tell we hold the key we name; it carries no secp key, so
  ## asking discloses nothing else (exo-a87), and no authority: a member still has to
  ## decide. Discovery, not entry.
  ##
  ## With no join key seen yet we pull the store's retained frames, and if there is
  ## still none, ask the room to announce one; a synchronous transport answers inside
  ## that publish, an asynchronous one by the next retry. False: nothing was sent yet.
  s.crypto.expectGrant()             # we asked: the member who admits us may hand us a key
  if s.beacons.len == 0:
    s.catchUp()
  if s.beacons.len == 0:
    discard s.transport.publish(s.topic, @[FrameBeaconRequest] & randomBytes(16))
  if s.beacons.len == 0: return false
  let bytes = encodeJoinRequest(request)
  for b in s.beacons:
    discard s.transport.publish(s.topic, @[FrameJoinRequest] & s.crypto.sealJoinRequest(b, bytes))
  true

proc members*(s: CoordinationSession): seq[Member] = s.crypto.members()
proc membersAt*(s: CoordinationSession, epoch: int): seq[Member] = s.crypto.membersAt(epoch)
  ## Who held the key of `epoch` (as this member knows it): who may author an event sealed in it.
proc epoch*(s: CoordinationSession): int = s.crypto.epoch()
proc securityLevel*(s: CoordinationSession): SecurityLevel = s.crypto.securityLevel()
  ## The CONFIDENTIALITY level the room's crypto seam provides (null ladder, exo-1ec.5) —
  ## the real epoch layer, or the null base. The other axes are the driver's (authentication)
  ## and the log's (provenance); the hosted `security_levels` combines all three.
  ## The current membership epoch (monotonic; bumps on every admit/removal).
  ## The ADMITTED roster of the current epoch (recipients of the epoch key) —
  ## distinct from `pendingRequests` (join requests not yet admitted).

proc nodeInfo*(s: CoordinationSession): string = s.transport.nodeInfo()
proc rlnState*(s: CoordinationSession): string = s.transport.rlnState()
proc mixInputs*(s: CoordinationSession): MixInputs = s.transport.mixInputs()
  ## The transport node's mix path (exo-dcc.4), for the mix status row.
  ## The transport node's live view of itself (delivery: getNodeInfo) — for the
  ## connectivity indicators. "{}" for the in-process transport / a down node.

proc selfIdentity*(s: CoordinationSession): Member = s.crypto.identity()
  ## Our own member key, so the roster can flag which entry is us.

proc pendingRequests*(s: CoordinationSession): seq[JoinRequest] =
  ## Join requests awaiting a member's decision, each already checked to be signed by the
  ## identity it names, for this room. A relaunch's catch-up replays the topic in order, so
  ## a request is read before the grant that answered it (exo-7b3): anyone the current
  ## epoch already holds is not waiting.
  let members = s.crypto.members()
  s.pending.filterIt(it.enc notin members)

proc pendingJoins*(s: CoordinationSession): seq[Member] = s.pendingRequests().mapIt(it.enc)

type EventSigner* = proc(e: Event): Event {.closure.}
  ## Signs an author-bearing event as this member (authorship.signAuthored), handed in by
  ## the caller so the session needs no keystore: authorship.admitAs / expelAs.

proc admit*(s: CoordinationSession, joiner: Member, sign: EventSigner = nil) =
  ## Admit a joiner (an existing member's decision): re-key forward and publish the
  ## grants so every member of the new epoch — the joiner included — gets its key.
  ## The joiner receives only this epoch's key, never earlier ones (F-16).
  for frame in s.crypto.admit(joiner):
    if s.journal != nil: s.journal(@[FrameControl] & frame)
    discard s.transport.publish(s.topic, @[FrameControl] & frame)
  s.pending = s.pending.filterIt(it.enc != joiner)
  # Record the transition IN the log (exo-275 / M4): sealed under the NEW epoch, so
  # the joiner reads its own admission and nothing before it (F-16), and every
  # member's history + provenance fold shows the re-key from the same log.
  let me = hexOf(toBytes(s.crypto.identity()))
  let ev = membershipEvent(s.crypto.epoch(), hexOf(toBytes(joiner)), author = me)
  s.publish(if sign != nil: sign(ev) else: ev)
  # The new epoch has a new join key; announce it so the next asker seals to a key
  # every current member (the new one included) can open.
  s.announceBeacon()

proc expel*(s: CoordinationSession, member: Member, sign: EventSigner = nil) =
  ## Remove a member from the room's encryption (exo-267.6), a member's decision under the
  ## room's rule: re-key forward without them and publish the grants to everyone who
  ## remains. The removal is recorded IN the log under the new epoch, so every remaining
  ## member's history and who-can-read view show it; the removed member cannot read it,
  ## nor anything after it. What they held before stays theirs (F-16 is forward only).
  if member notin s.crypto.members(): return
  for frame in s.crypto.expel(member):
    if s.journal != nil: s.journal(@[FrameControl] & frame)
    discard s.transport.publish(s.topic, @[FrameControl] & frame)
  let me = hexOf(toBytes(s.crypto.identity()))
  let ev = removalEvent(s.crypto.epoch(), hexOf(toBytes(member)), author = me)
  s.publish(if sign != nil: sign(ev) else: ev)
  s.announceBeacon()

proc admitInvited*(s: CoordinationSession, invitee: Member, sign: EventSigner = nil): bool =
  ## Admit someone this member invites by name (exo-dcc.29): the invite IS the member's
  ## decision, and the identity is the one the member holds for them, so there is no
  ## request to wait for and nothing to verify. The grant waits in the store, so the
  ## invitee is a member on arrival and reads the room from here on, never before (F-16).
  ## Only a member of the current epoch can admit; someone already in is left alone (no
  ## re-key). True when the invitee is a member afterwards.
  let members = s.crypto.members()
  if invitee in members: return true
  if s.crypto.identity() notin members: return false
  s.admit(invitee, sign)
  true

proc leave*(s: CoordinationSession) =
  ## Stop following this room here (exo-dcc.28): no more of its traffic is taken. The log
  ## and keys stay what they were, so joining the topic again reads the room back from
  ## the store and the keystore. The others are not told; nothing re-keys.
  s.transport.unsubscribe(s.topic)
  s.transport.detach()

proc catchUp*(s: CoordinationSession) =
  ## Offline catchup (F-15): pull the store's retained envelopes for the topic and
  ## ingest the ones we can open. Idempotent — the log dedups (R-2/R-4), and
  ## envelopes from epochs we lack keys for are skipped (F-16).
  for m in s.transport.storeQuery(s.topic):
    s.ingestEnvelope(m)

proc poll*(s: CoordinationSession) =
  ## Drive inbound delivery. For a foreign-thread transport (delivery) this
  ## dispatches queued messages on this thread (GC-safe); for a synchronous one
  ## (LocalTransport) it is a no-op — messages already arrived via publish. The
  ## host calls this in its loop.
  s.transport.poll()

proc heads*(s: CoordinationSession): seq[EventId] = s.log.heads()
  ## what a new event published now would name in `after`

proc state*(s: CoordinationSession): State = s.log.state()
proc digest*(s: CoordinationSession): string = s.log.state().stateDigest
