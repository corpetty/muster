## The delivery node config muster hands to createNode, from the fleet config it holds
## (exo-eb6.1). Pure: tested without a node.
##
## muster's fleet configs (infra/fleets/*.json, the module's built-in presets) name a
## `preset` and list the fleet's `entryNodes` at the top level. muster needs those
## nodes itself: they are the store peers its catch-up queries. Delivery v0.3.0 reads
## the config two ways. A config of only layered keys (`preset`, `mode`,
## `messagingOverrides`, …) boots the preset's network with OS-assigned ports. One
## bare key beside them, `entryNodes` included, switches it to the legacy flat shape,
## whose TCP port defaults to 60000 and whose sharding is static with no shards, so a
## second instance on the same machine cannot start and the room's topics go unrouted.
## So beside a preset the entry nodes go inside `messagingOverrides`, as `entry-node`,
## which replaces the preset's own list (exo-5e2). A preset's list is compiled into
## delivery and goes stale when the fleet is re-keyed: on 2026-12-01 every logos.dev
## node had a new peer id, delivery 0.3.3 and 0.4.0 both still carried the old ones, and
## a node booted on the preset alone dialled none of the fleet. A config that sets
## `entry-node` itself keeps its own.
##
## QUIC is off unless asked for. Delivery v0.3.0 dials QUIC first. From where muster
## was tested, every QUIC dial to the logos.dev fleet timed out after 3 s, and store
## queries failed with PEER_DIAL_FAILURE, while TCP to the same nodes connected. A
## config that sets `quic-support` itself, or MUSTER_DELIVERY_QUIC=1, keeps it on.
##
## The node is asked to log at INFO unless the config or the caller names a level
## (exo-9eed). Delivery's own fleet configs say DEBUG. Beside a preset the level goes inside
## `messagingOverrides` (`log-level`): a bare top-level key there is refused ("Unrecognized
## configuration option(s) found: logLevel"), and delivery treats `logLevel` and `log-level`
## as one option, refusing a config that sets both. Measured 2026-10-06 on logos.dev: at
## delivery v0.3.0 the node accepts the level and still logs DEBUG (~700-800 lines a
## minute either way), an upstream bug (exo-9eed notes); the level is sent so it takes
## effect once delivery applies it. A flat config takes `logLevel` at the top, as muster's
## local configs always have.
##
## Sends go through the mixnet when the `mix` setting asks (exo-dcc.4). Delivery v0.3
## routes a send through mix when `anonymityLevel` is above None, and mounts mix itself:
## `preferred` tries mix and falls back to the plain path when mix cannot carry the
## message, `required` never takes the plain path. Off, the default, sends nothing new,
## so createNode is what it was before the setting existed. Beside a preset the level goes
## inside `messagingOverrides`; a flat config takes it at the top. A config that names its
## own level, or sets mix off itself, wins: delivery refuses a level above None beside
## mix=false. Mix carries sends only: store queries, muster's catch-up among them, still
## leave from the node's own address (docs/labbook/mixnet-on-delivery-03.md).

import std/[json, strutils]

type
  NodeConfig* = object
    createNode*: string        ## the JSON handed to delivery's createNode
    storePeers*: seq[string]   ## the fleet's nodes, for muster's own store catch-up

  MixLevel* = enum
    ## the `mix` setting: whether muster asks delivery to send through the mixnet
    mixOff = "off"             ## delivery's default (None): never mix
    mixPreferred = "preferred" ## mix first, the plain path when mix cannot carry it
    mixRequired = "required"   ## mix only: a send mix cannot carry fails

const
  DefaultFleet* = "logos.dev"
  FleetPresets* = [
    # infra/fleets/<name>.json's delivery_createNode_config, verbatim: the module carries
    # its fleets so delivery works out of the box (invariant 8 says the infra is
    # user-configurable, not that it must start empty). Peer ids rotate when a node is
    # re-keyed: run infra/fleets/refresh.sh and paste here; delivery_node_config_test
    # refuses a copy that differs from infra/fleets.
    ("logos.dev", """{"mode":"Core","preset":"logos.dev","entryNodes":["/dns4/delivery-01.ac-cn-hongkong-c.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAmGrh92YTu2UpCHeY8tWAfUhwCkzt48zcX2jjrimQrbEbq","/dns4/delivery-01.do-ams3.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAmQabBHENv6kgCHAT8Cic517WQqE6RRtrmKVRCDVfazVNj","/dns4/delivery-01.gc-us-central1-a.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAkwEoBh8ALMQDQbK2augCbpc4Ex8mt4e2JWpP9xnSPetoi","/dns4/delivery-02.ac-cn-hongkong-c.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAm4e3iRT5XumvXDGy2Xa2XybTJsLtqkTiEQacjs2zq661K","/dns4/delivery-02.do-ams3.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAmHCgyhHbfhoSdWcsU1ka7Dpx9ZEXfi2qDqSGL2RwnNv4t","/dns4/delivery-02.gc-us-central1-a.logos.dev.status.im/tcp/30303/p2p/16Uiu2HAm9FDUrL2iGDsEFYntjLAFrZEoENgEYjHvPvM14acFCZ3Z"]}"""),
    ("logos.test", """{"mode":"Core","preset":"logos.test","entryNodes":["/dns4/node-01.ac-cn-hongkong-c.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmLMrXFsmuf8vB9hffn9DuKmjeY1uTsCjZwDrVyBtcBB45","/dns4/node-01.do-ams3.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmN2cCRGr3UWnuvrguHWGPbey2KjCwiCRHE1ELYiPob9uH","/dns4/node-01.gc-us-central1-a.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmF2zynDrd5N4C3feScpojZy7B7guRcqtVhvynTrmUWqcG","/dns4/node-02.ac-cn-hongkong-c.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmUZVardTBhqmmTK6wHUAm3SB66mEv5SdfoKwf2X77wTk9","/dns4/node-02.do-ams3.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmPafWwkUdmfNmm9agyNaKhHPkwLKRJx2WzP4YxCtZpsGT","/dns4/node-02.gc-us-central1-a.logos.test.status.im/tcp/30303/p2p/16Uiu2HAmNaXL7SXLyAyqAPxpBDayVnD9R9S5AyMZUhoK6C2L5uEc"]}"""),
  ]

proc fleetPreset*(name: string): string =
  ## The createNode config of a fleet muster carries, by its short name; "" for any other.
  for (n, c) in FleetPresets:
    if n == name: return c
  ""

const LogLevels* = ["TRACE", "DEBUG", "INFO", "NOTICE", "WARN", "ERROR", "FATAL"]

proc parseMixLevel*(s: string): (bool, MixLevel) =
  ## The setting's value, in any case. (false, mixOff) for anything else.
  case s.strip().toLowerAscii()
  of "off": (true, mixOff)
  of "preferred": (true, mixPreferred)
  of "required": (true, mixRequired)
  else: (false, mixOff)

proc anonymityLevelFor*(m: MixLevel): string =
  ## delivery's `anonymityLevel` for the setting
  case m
  of mixOff: "None"
  of mixPreferred: "Preferred"
  of mixRequired: "Required"

proc keyCI(j: JsonNode, name: string): string =
  ## the key of `j` that delivery reads as `name` (it compares keys lowercased), "" if none
  if j == nil or j.kind != JObject: return ""
  for k in j.keys:
    if k.toLowerAscii() == name.toLowerAscii(): return k
  ""

proc anonymityOf*(createNode: string): string =
  ## The level a createNode config asks delivery for: "None", "Preferred" or "Required",
  ## read from messagingOverrides, else the top ("None" when it names none or is not a
  ## JSON object).
  var j: JsonNode
  try: j = parseJson(createNode)
  except CatchableError: return "None"
  if j.kind != JObject: return "None"
  let mo = keyCI(j, "messagingOverrides")
  for layer in [(if mo.len > 0: j[mo] else: nil), j]:
    let k = keyCI(layer, "anonymityLevel")
    if k.len > 0 and layer[k].kind == JString:
      return (case layer[k].getStr().strip().toLowerAscii()
              of "preferred": "Preferred"
              of "required": "Required"
              else: "None")
  "None"

proc nodeConfigFor*(cfgJson: string, quic = false, logLevel = "INFO", mix = mixOff): NodeConfig =
  var j: JsonNode
  try: j = parseJson(cfgJson)
  except CatchableError: return NodeConfig(createNode: cfgJson)
  if j.kind != JObject: return NodeConfig(createNode: cfgJson)
  if j.hasKey("entryNodes") and j["entryNodes"].kind == JArray:
    for n in j["entryNodes"]:
      if n.kind == JString and n.getStr().len > 0: result.storePeers.add n.getStr()
  let preset = j.hasKey("preset") and j["preset"].kind == JString and j["preset"].getStr().len > 0
  if preset:
    if j.hasKey("entryNodes"): j.delete("entryNodes")
    if not j.hasKey("messagingOverrides") or j["messagingOverrides"].kind != JObject:
      j["messagingOverrides"] = newJObject()
    let mo = j["messagingOverrides"]
    if result.storePeers.len > 0 and keyCI(mo, "entry-node").len == 0 and
        keyCI(mo, "entryNodes").len == 0:
      mo["entry-node"] = %result.storePeers
    if not quic and not j["messagingOverrides"].hasKey("quic-support"):
      j["messagingOverrides"]["quic-support"] = %false
  let level = (if logLevel.toUpperAscii() in LogLevels: logLevel.toUpperAscii() else: "INFO")
  if preset:
    let mo = j["messagingOverrides"]
    if not mo.hasKey("log-level") and not mo.hasKey("logLevel"): mo["log-level"] = %level
  elif j.len > 0 and not j.hasKey("logLevel"):
    j["logLevel"] = %level
  if mix != mixOff and j.len > 0:
    let layer = (if preset: j["messagingOverrides"] else: j)
    let mixKey = keyCI(layer, "mix")
    let mixOffInConfig = mixKey.len > 0 and layer[mixKey].kind == JBool and not layer[mixKey].getBool()
    if keyCI(layer, "anonymityLevel").len == 0 and not mixOffInConfig:
      layer["anonymityLevel"] = %anonymityLevelFor(mix)
  result.createNode = $j

proc nodeStartedElsewhere*(createNodeReply: string): bool =
  ## Whether delivery refused createNode because its node already exists (exo-dcc.24). In
  ## Basecamp one delivery node serves every module, and the first to call createNode picks
  ## its fleet, so this means another app chose the network and Muster's own fleet setting
  ## did not apply. A missing or unparsable reply is no evidence either way: false.
  try:
    let j = parseJson(createNodeReply)
    if j.kind != JObject or j{"success"}.getBool(true): return false
    j{"error"}.getStr().toLowerAscii().contains("already initialized")
  except CatchableError: false
