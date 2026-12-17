## Author-signed events (exo-f76) — what the room says a member did is only what
## that member signed (invariant 9).
##
## A log event is sealed to the room under the membership epoch key, which proves a
## member sent it but not which one. Most kinds need no more: an approval is verified
## by its driver, an attestation and a key binding carry their own signatures, and the
## rest (propose, policy, context, submit, final, membership) name no author. These kinds
## name their author with a plain string, and a view reads that string back as "who did
## it":
##
##   message/<id>                         the author is the value's "author"
##   intent/<id>/decline/<who>            the card's Deny
##   intent/<id>/material/<req>/<who>     a material share
##   account/<caip10>/disclose/<who>      an account disclosure
##   frost/<cid>/open                     a FROST ceremony's open: the value's "author" the opener (exo-3b3.13)
##   frost/<cid>/join/<who>               a FROST ceremony join
##   frost/<cid>/pmsg1|pmsg2/<who>        <who>'s ChillDKG step message, its host key in the value (exo-3b3.13)
##   intent/<id>/part/<part>/<step>       a part report (exo-a90.2): the value's "author"
##   intent/<id>/proposer/<who>           who proposed the intent (exo-770)
##   intent/<id>/context, /read/<field>   its signing context and recorded reads, the value's
##                                        "author" — only a proposer's count (exo-ea8)
##   membership/<e>/admit|remove/<who>    a re-key, the value's "author" the member who made it (exo-045)
##   lmsig/<ck>/key/<who>                 a member's lez-msig approval key (exo-0d3)
##   member/<who>/account/<id>[/retract]  an account of <who>'s own, disclosed or taken back (exo-1f9)
##   member/<who>/chat                    <who>'s chat address for this session (exo-7a5)
##   lmsig/<ck>/chat                      a lez-msig's chat group, the value's "author" the member
##                                        whose client created it (exo-7a5)
##   lmsig/<ck>/gms/<who>                 a private lez-msig's group secret, sealed to <who>,
##                                        and the value's "author" the opener (exo-efa)
##   lmsig/<ck>/note/<n>/<who>            its note after its n-th transaction, sealed to <who>;
##                                        the value's "author" the member who sent it
##   lmsig/<ck>/feenote/<n>/<who>         on LEZ v0.4, its group fee account's n-th note (D17),
##                                        sealed and authored the same way (exo-05f)
##   lmsig/<ck>/rotate/<ck'>              D19: a rotation's successor, the value's "author" the
##                                        member proposing it (exo-3dc)
##   lmsig/<ck>/context/<who>             the multisig's record re-sent to a member added later,
##                                        the value's "author" the member who sent it (exo-5a52)
##   xmsig/<cid>/join/<who>               a Monero multisig setup join (exo-dcc.34.2)
##   xmsig/<cid>/kex/<r>/<who>            that member's wallet's round r of the key exchange
##   intent/<id>/xsync|xtx/<who>/<i>/<n> a Monero multisig spend's sync data or transaction
##                                        set, from that member's wallet (exo-dcc.34.3)
##   circle/<caip10>/<round>/paid/<who>  a circle member's pay-in report, naming its transaction
##                                        (exo-267.3)
##   file/<fid>[/…]                      the room swarm (exo-4d0.4): a seed names the member
##                                        in its key, a share or retract the value's "author"
##
## Each of those carries `authorSig`: the named author's Ed25519 signature (the
## encryption identity's signing half, F-14) over a domain-separated hash-input record
## of (room topic, key, parents, author, the value's dCBOR without the signature). So a
## signature binds to one room (a genuine event replayed into another room fails, as
## invariant 2 asks of every signature), to one exact event (an edited body or new
## parents fail), and to one author (only that member's key verifies). The value is
## hashed as dCBOR, not as JSON text: two JSON spellings of the same value sign the same,
## and a float anywhere in it refuses (invariant 5).
##
## `authenticEvents` is the read path: it drops an author-bearing event whose
## signature does not verify and passes every other event through untouched. A session's
## `roomEvents` also drops one whose author was not a member of the epoch it was sealed
## in (exo-3b3): a member cannot speak as an identity the room never admitted. The log
## itself keeps whatever it received — a forgery stays in the raw log, where a proof
## can still account for it — and state is reduce(authenticEvents(log)), still a pure
## function of log + room (invariant 4). Classification is by the key's kind segment,
## not its exact shape, so no key a fold would read as author-bearing slips through
## unclassified. Nothing here raises on a hostile event (exo-cf7): it is dropped.

import std/[json, strutils, tables, algorithm]
import ../log/log
import ../dcbor/dcbor
import ../hashing/hash_input
import ../crypto/curve25519
import ../crypto/keystore
import ./session

const
  AuthorDomain* = "muster.event.author.v1"
  AuthorSigField* = "authorSig"

type AuthorshipError* = object of CatchableError

proc normHex(s: string): string =
  result = s.toLowerAscii()
  if result.startsWith("0x"): result = result[2 .. ^1]

proc unhex(s: string): seq[byte] =
  ## Strict: an odd length or a non-hex character is empty (never a raise).
  let h = normHex(s)
  if h.len mod 2 != 0: return @[]
  for i in 0 ..< h.len div 2:
    var b = 0
    for c in h[2*i .. 2*i+1]:
      let d = (case c
               of '0'..'9': ord(c) - ord('0')
               of 'a'..'f': ord(c) - ord('a') + 10
               else: -1)
      if d < 0: return @[]
      b = b * 16 + d
    result.add byte(b)

proc hexOf(b: openArray[byte]): string =
  const d = "0123456789abcdef"
  for x in b: (result.add d[int(x shr 4)]; result.add d[int(x and 0x0F)])

proc cborOfJson(j: JsonNode): CborValue =
  ## A JSON value as dCBOR, so the signed bytes do not depend on JSON spelling. dCBOR
  ## has no place for a float on a signing path (invariant 5): one refuses.
  case j.kind
  of JObject:
    var pairs: seq[(CborValue, CborValue)]
    for k, v in j: pairs.add (cbText(k), cborOfJson(v))
    cbMap(pairs)
  of JArray:
    var items: seq[CborValue]
    for v in j: items.add cborOfJson(v)
    cbArray(items)
  of JString: cbText(j.getStr())
  of JInt: cbInt(j.getBiggestInt())
  of JBool: cbBool(j.getBool())
  of JNull: cbNull()
  of JFloat: raise newException(AuthorshipError, "a float has no canonical form on a signing path")

proc authorOf*(e: Event): tuple[authored: bool, author: string] =
  ## Whether this event's kind names an author, and the author it names ("" when the
  ## key is too short to name one — still author-bearing, so it can never verify).
  let p = e.key.split('/')
  if p[0] == "message":
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p.len >= 3 and p[0] == "intent" and p[2] == "part":
    # a part report (exo-a90.2): the author is the value's "author" — the debtor for a
    # "settled", the creditor for a "confirmed" — never the part named in the key
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p[0] == "file":
    # the room swarm (exo-4d0.4): every `file/` event names its author — a seed the
    # member in its key, a share or a retract the value's "author"
    if p.len >= 3 and p[2] == "seed": return (true, (if p.len >= 4: p[3] else: ""))
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p.len >= 3 and p[0] == "frost" and p[2] == "open":
    # a FROST ceremony's open (exo-3b3.13): the opener is the value's "author", so a rival
    # open names who made it, and an unsigned one is no open
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p.len >= 3 and p[0] == "intent" and p[2] in ["context", "read"]:
    # an intent's context and its recorded reads (exo-ea8): the value's "author"
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p[0] == "membership":
    # an admit or a removal (exo-045): the value's "author", the member who re-keyed
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p.len >= 3 and p[0] == "lmsig" and p[2] in ["gms", "note", "feenote", "chat", "rotate", "context"]:
    # a private lez-msig's sealed copies (exo-efa): the key names the member it is sealed
    # to, the value's "author" the member who sealed it
    var author = ""
    try:
      let j = parseJson(e.value)
      if j.kind == JObject: author = j{"author"}.getStr()
    except CatchableError: discard
    return (true, author)
  if p.len >= 3:
    if p[0] == "intent" and p[2] == "decline": return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "intent" and p[2] == "material": return (true, (if p.len >= 5: p[4] else: ""))
    if p[0] == "account" and p[2] == "disclose": return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "frost" and p[2] in ["join", "pmsg1", "pmsg2"]: return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "intent" and p[2] == "proposer": return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "lmsig" and p[2] == "key": return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "member" and p[2] == "account": return (true, p[1])
    if p[0] == "member" and p[2] == "chat": return (true, p[1])
    if p[0] == "circle" and p.len >= 5 and p[3] == "paid": return (true, p[4])
    if p[0] == "xmsig" and p[2] == "join": return (true, (if p.len >= 4: p[3] else: ""))
    if p[0] == "xmsig" and p[2] == "kex": return (true, (if p.len >= 5: p[4] else: ""))
    if p[0] == "intent" and p[2] in ["xsync", "xtx"]: return (true, (if p.len >= 4: p[3] else: ""))
  (false, "")

proc claimOf(room: string, e: Event, author: string, body: JsonNode): HashInput =
  var parents = e.parents
  sort(parents)
  var ps: seq[CborValue]
  for p in parents: ps.add cbText(p)
  var unsigned = newJObject()
  for k, v in body:
    if k != AuthorSigField: unsigned[k] = v
  hashInput(AuthorDomain, @[
    ("room", cbText(room)),
    ("key", cbText(e.key)),
    ("parents", cbArray(ps)),
    ("author", cbText(normHex(author))),
    ("value", cborOfJson(unsigned)),
  ])

proc bodyOf(e: Event): JsonNode =
  ## The event's value as a JSON object, or raise: every author-bearing kind carries one.
  let j = parseJson(e.value)
  if j.kind != JObject: raise newException(AuthorshipError, "an author-bearing value is a JSON object")
  j

proc authorDigest*(room: string, e: Event): array[32, byte] =
  ## What the author signs for `e` in `room` (its signature field ignored). Raises on
  ## an event that cannot carry an author signature.
  let (authored, author) = authorOf(e)
  if not authored: raise newException(AuthorshipError, "not an author-bearing event: " & e.key)
  digest(claimOf(room, e, author, bodyOf(e)))

proc signAuthored*(ks: Keystore, room: string, e: Event): Event =
  ## `e` with its author's signature added. Only the author can sign: an event naming
  ## anyone but this keystore's encryption identity is refused.
  let (authored, author) = authorOf(e)
  if not authored: raise newException(AuthorshipError, "not an author-bearing event: " & e.key)
  if normHex(author) != hexOf(ks.encIdentity().toBytes()):
    raise newException(AuthorshipError, "an event can only be signed by the member it names")
  var body = bodyOf(e)
  body[AuthorSigField] = %hexOf(ks.edSignRecord(claimOf(room, e, author, body)))
  Event(parents: e.parents, key: e.key, value: $body)

proc authorVerified*(room: string, e: Event): bool =
  ## An author-bearing event's signature verifies against the author it names, in this
  ## room. Anything malformed is false, never a raise.
  try:
    let (authored, author) = authorOf(e)
    if not authored: return false
    let id = unhex(author)
    if id.len != 64: return false
    let body = bodyOf(e)
    if not body.hasKey(AuthorSigField) or body[AuthorSigField].kind != JString: return false
    let sigBytes = unhex(body[AuthorSigField].getStr())
    if sigBytes.len != 64: return false
    var sig: Ed25519Sig
    for i in 0 ..< 64: sig[i] = sigBytes[i]
    let d = digest(claimOf(room, e, author, body))
    edVerify(encIdentityFromBytes(id).ed, d, sig)
  except CatchableError:
    false

# ── `after`, signed by the author (C5, exo-dde.15; docs/design/causal-parents.md §5) ────
# The author signs the heads they had seen — `afterSig`, over the room, the event's id and
# its sorted `after` — beside the signature over the event itself. Both `after` and
# `afterSig` are outside the id, so a copy with another `after` is the same event: it
# never drops the event (its author signature still verifies), it only loses its ordering
# claim when no signature covers it. The authentic view reads, of an author-bearing
# event's copies, the one whose `after` its author signed.

const AfterDomain* = "muster.event.after-claim.v1"

proc afterClaimRecord*(room: string, e: Event): HashInput =
  var a = e.after
  sort(a)
  var arr: seq[CborValue]
  for x in a: arr.add cbText(x)
  hashInput(AfterDomain, @[("room", cbText(room)), ("id", cbText(eventId(e))),
                           ("after", cbArray(arr))])

proc afterClaim*(room: string, e: Event): array[32, byte] =
  ## What an after-claim's signature covers: SHA-256 of `afterClaimRecord`.
  digest(afterClaimRecord(room, e))

proc signAfter*(ks: Keystore, room: string, e: Event): Event =
  ## `e` with its author's signature over its `after`.
  result = e
  result.afterSig = hexOf(ks.edSignRecord(afterClaimRecord(room, e)))

proc afterVerified*(room: string, e: Event): bool =
  ## An author-bearing event's `after` is signed by the author it names, in this room.
  try:
    let (authored, author) = authorOf(e)
    if not authored or e.after.len == 0: return false
    let id = unhex(author)
    let sigBytes = unhex(e.afterSig)
    if id.len != 64 or sigBytes.len != 64: return false
    var sig: Ed25519Sig
    for i in 0 ..< 64: sig[i] = sigBytes[i]
    edVerify(encIdentityFromBytes(id).ed, afterClaim(room, e), sig)
  except CatchableError:
    false

proc authenticEventsWith(events: seq[Event],
                         authorOk, afterOk: proc(e: Event): bool {.closure.}): seq[Event] =
  var chosen = initOrderedTable[EventId, Event]()
  for e in events:
    if not authorOf(e).authored:
      result.add e
      continue
    if not authorOk(e): continue
    let id = eventId(e)
    var c = e
    if not afterOk(c): (c.after = @[]; c.afterSig = "")
    if id notin chosen: chosen[id] = c
    else:
      let held = chosen[id]
      let heldSigned = held.after.len > 0
      let cSigned = c.after.len > 0
      if cSigned and (not heldSigned or afterDigest(c) < afterDigest(held)): chosen[id] = c
  for _, e in chosen: result.add e

proc authenticEvents*(events: seq[Event], room: string): seq[Event] =
  ## The events a room's views may read: every author-bearing event whose author signed
  ## it — one copy per id, the one whose `after` its author signed (the smallest by
  ## afterDigest among those), else the event with no ordering claim — and every event
  ## that names no author, as given.
  authenticEventsWith(events,
    proc(e: Event): bool = authorVerified(room, e),
    proc(e: Event): bool = afterVerified(room, e))

proc roomEvents*(s: CoordinationSession): seq[Event] =
  ## The session's log as the room's views read it: `authenticEvents` over the raw log,
  ## each verdict cached (a pure function of the room and what it covers): the author
  ## signature by event id, the `after` signature by id, signature and `after` — so a
  ## copy that reuses a genuine signature over another `after` is checked, never assumed.
  let room = s.topic
  var rosters = initTable[int, seq[string]]()
  proc memberOf(author: string, epoch: int): bool =
    if epoch notin rosters:
      var hs: seq[string]
      for m in s.membersAt(epoch): hs.add hexOf(m.toBytes())
      rosters[epoch] = hs
    rosters[epoch].len == 0 or normHex(author) in rosters[epoch]
  authenticEventsWith(s.log.allVariants(),
    proc(e: Event): bool =
      let id = eventId(e)
      if id notin s.authorChecked: s.authorChecked[id] = authorVerified(room, e)
      if not s.authorChecked[id]: return false
      # and the author was a member of the epoch it was sealed in (exo-3b3, FS-2): a
      # signature by an identity the room never admitted names no one in it
      if id in s.sealedIn and not memberOf(authorOf(e).author, s.sealedIn[id]): return false
      true,
    proc(e: Event): bool =
      if e.after.len == 0: return false
      let k = eventId(e) & "|" & e.afterSig & "|" & e.after.join(",")
      if k notin s.afterChecked: s.afterChecked[k] = afterVerified(room, e)
      s.afterChecked[k])

proc publishAuthored*(s: CoordinationSession, ks: Keystore, e: Event) =
  ## Sign an author-bearing event as this member, for this room, and publish it — with
  ## the heads this member had seen in `after`, signed too (C5). One it already holds is
  ## re-sealed as held (publish), so its order stays the one first published.
  var signed = signAuthored(ks, s.topic, e)
  if not s.log.find(eventId(signed)).found:
    signed.after = s.heads()
    signed = signAfter(ks, s.topic, signed)
  s.publish(signed)

proc admitAs*(s: CoordinationSession, ks: Keystore, joiner: EncIdentity) =
  ## Admit `joiner` as this member: the re-key, and its membership record signed (exo-045).
  s.admit(joiner, proc(e: Event): Event = signAuthored(ks, s.topic, e))

proc expelAs*(s: CoordinationSession, ks: Keystore, member: EncIdentity) =
  ## Remove `member` as this member: the re-key, and its removal record signed (exo-045).
  s.expel(member, proc(e: Event): Event = signAuthored(ks, s.topic, e))

proc admitInvitedAs*(s: CoordinationSession, ks: Keystore, invitee: EncIdentity): bool =
  s.admitInvited(invitee, proc(e: Event): Event = signAuthored(ks, s.topic, e))
