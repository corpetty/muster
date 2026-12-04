## A zone's LEZ line and what each path does with it (exo-0d3, the LEZ v0.4.1 port's review):
##   1. only a JSON-RPC method-not-found answer to getZoneId reads as LEZ v0.4.0-rc3; a timeout, a
##      reset or another error raises, and a failed read is never kept as a line;
##   2. a v0.4.0-rc3 zone is refused by one name (unsupported-zone) on every path: the prover choice,
##      the fit check, the posture of an open, a public send, a private fund or top-up, the payer;
##   3. a v0.4.1 member account is the one its member key's nonce-0 key state names, the same for
##      lez_member_account (memberAccountOn) and for the account a private multisig pays from (payer);
##   4. a v0.4 prover fits only at 0.3.x, which reports its version: a 0.2.x one (LEZ v0.4.0-rc3's)
##      is refused, naming lez_msig_v04_module 0.3.x.
## No chain: an unreachable sequencer and lines set by hand. Needs the secp closure.

import std/[json, options, osproc, sequtils, streams, strutils]
import stint
import ../src/crypto/keystore
import ../src/lez/tx as leztx
import ../src/lez/keys04
import ../src/wallet/types
import ../src/wallet/lez_multisig_live
import ../src/wallet/msig_prover
import ../src/wallet/lez_msig_chain
import ../src/wallet/lez_msig_private

var fails = 0
template check(cond: bool, what: string) =
  if cond: echo "  ok   ", what
  else:
    echo "  FAIL ", what
    inc fails

proc key32(b: byte): array[32, byte] = (for i in 0 ..< 32: result[i] = b)
let ks = newInMemoryKeystore(key32(0x31), key32(0x32))
let program = newSeq[byte](32)
const Label = "lez-member/0"

echo "1. the line: method-not-found is rc3, any other failure raises and is not kept"
check(isMethodNotFound("""LEZ getZoneId: {"code":-32601,"message":"Method not found"}"""), "JSON-RPC -32601 is method-not-found")
check(not isMethodNotFound("LEZ getZoneId: request timed out after 5000 ms"), "a timeout is not")
check(not isMethodNotFound("LEZ getZoneId: Connection reset by peer"), "a reset is not")
check(not isMethodNotFound("""LEZ getZoneId: {"code":-31902,"message":"sequencer is not online"}"""), "another error code is not")
check(not isMethodNotFound("LEZ getZoneId: cooling down {after 3 failures}"), "a cooldown is not")
var asked = false
check(zoneLineFrom(false, proc(): Option[seq[byte]] = (asked = true; none(seq[byte]))).line == LineV03 and not asked,
      "shards: v0.3, and getZoneId is not asked")
check(zoneLineFrom(true, proc(): Option[seq[byte]] = some(newSeq[byte](32))).line == LineV04, "actor states and a zone id: v0.4 (LEZ v0.4.1)")
check(zoneLineFrom(true, proc(): Option[seq[byte]] = none(seq[byte])).line == LineV04Rc3, "actor states, method-not-found: v0.4.0-rc3")
var raised = false
try: discard zoneLineFrom(true, proc(): Option[seq[byte]] = raise newException(WalletError, "LEZ getZoneId: timed out"))
except WalletError: raised = true
check(raised, "actor states and a timed-out getZoneId: raises, no line")
block:
  let c = newMsigLive(newLezRpc("http://127.0.0.1:1"), ks, "lez:local", program, Label)
  var failed = false
  try: discard c.zoneLine()
  except CatchableError: failed = true
  check(failed and c.line == "", "an unreachable zone: zoneLine raises and leaves the line unread (never cached)")
block:
  # a fake sequencer, through the real JSON-RPC client: /mnf answers method-not-found as LEZ's
  # jsonrpsee does, /ok a zone id, /hang never answers (the read budget runs out)
  let server = """
import http.server, json, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/hang':
            time.sleep(30); return
        if self.path == '/mnf':
            body = {"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32601, "message": "Method not found"}}
        else:
            body = {"jsonrpc": "2.0", "id": req["id"], "result": "ab" * 32}
        out = json.dumps(body).encode()
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)
s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
"""
  let p = startProcess("python3", args = ["-c", server], options = {poUsePath})
  let port = p.outputStream.readLine().strip()
  defer: p.terminate()
  let base = "http://127.0.0.1:" & port
  check(newLezRpc(base & "/mnf").getZoneIdOpt().isNone, "a zone answering method-not-found has no zone id (rc3)")
  check(newLezRpc(base & "/ok").getZoneIdOpt() == some(newSeq[byte](32).mapIt(0xab'u8)), "a v0.4.1 zone answers its zone id")
  var timedOut = false
  try: discard newLezRpc(base & "/hang").getZoneIdOpt()
  except WalletError: timedOut = true
  check(timedOut, "a zone that never answers raises: not a line")

echo "2. a v0.4.0-rc3 zone: one refusal, on every path"
proc refusedBy(f: proc()): string =
  try: f()
  except UnsupportedZone as e: return e.msg
  ""
check(refusedBy(proc() = discard proverModuleFor(LineV04Rc3)) == Rc3Refusal, "proverModuleFor refuses it by name")
check(refusedBy(proc() = discard proverModuleFor("v9")).startsWith("unsupported-zone"), "and an unknown line, never guessing")
check(proverModuleFor(LineV04) == ProverModuleV04 and proverModuleFor(LineV03) == ProverModuleV03, "the two lines it serves")
let fit = proverFits(%*{"ok": true}, LineV04Rc3)
check(not fit.ok and fit.want == Rc3Refusal, "proverFits fits nothing to it, even the v0.3 module (it reports no line)")
for spec in [%*{}, %*{"private": true}, %*{"private": false}]:
  let p = msigPostureOf(spec, proc(): string = LineV04Rc3, proc(l: string): bool = true)
  check(not p.ok and p.error == "unsupported-zone" and p.detail == Rc3Refusal, "msigPostureOf " & $spec & ": unsupported-zone")
block:
  let p = msigPostureOf(%*{"private": false}, proc(): string = raise newException(WalletError, "down"), proc(l: string): bool = false)
  check(p.ok and not p.private, "public on a zone that cannot be read now: still opened (read again at create)")
block:
  let c = newMsigLive(newLezRpc("http://127.0.0.1:1"), ks, "lez:local", program, Label)
  c.line = LineV04Rc3
  check(refusedBy(proc() = discard c.payer()) == Rc3Refusal, "payer() refuses it")
  check(refusedBy(proc() = discard c.account(newSeq[byte](32))) == Rc3Refusal, "account() refuses it")
  let sent = c.sendMsig(@[LezShard(account: newSeq[byte](32), program: program)], newSeq[byte](40))
  check(not sent.ok and sent.error == Rc3Refusal, "a public send is refused, by the same name: " & sent.error)
block:
  let pc = newMsigPrivate(newLezRpc("http://127.0.0.1:1"), "http://127.0.0.1:1", ks, "lez:local", program, Label,
                          MsigProver(), newSeq[byte](32), newSeq[byte](32))
  pc.line = LineV04Rc3
  pc.note = @[1'u8]
  let t = pc.topUp(1000.u128)
  check(not t.ok and Rc3Refusal in t.error, "a private top-up is refused before any prover: " & t.error)
  let f = pc.fund(1000.u128)
  check(not f.ok and Rc3Refusal in f.error, "a private deposit too: " & f.error)

echo "3. a v0.4.1 member account: the one its nonce-0 key state names, for lez_member_account and payer()"
block:
  let state0 = ks.lezMemberKeyState04(Label, 0.u128)
  let on04 = memberAccountOn(ks, Label, LineV04)
  check(on04.id == accountIdOfKeyState04(state0) and on04.admitKey == state0 and state0.len == 33,
        "on v0.4: the account of the nonce-0 key state, admitted by that 33-byte key state")
  let on03 = memberAccountOn(ks, Label, LineV03)
  check(on03.id == publicAccountId(ks.lezMemberKey(Label)) and on03.admitKey == ks.lezMemberKey(Label),
        "on v0.3: the x-only key's account, as before")
  check(on04.id != on03.id, "the two lines name different accounts for one member key")
  let c = newMsigLive(newLezRpc("http://127.0.0.1:1"), ks, "lez:local", program, Label)
  c.line = LineV04
  check(c.payer() == on04.id, "a v0.4 multisig pays from the account lez_member_account names")
  c.line = LineV03
  check(c.payer() == on03.id, "a v0.3 one from the v0.3 account")

echo "4. a v0.4 prover fits at 0.3.x only"
block:
  let rc3Module = %*{"ok": true, "line": "v0.4", "busy": false}          # 0.2.x: no version in its health
  let v021 = %*{"ok": true, "line": "v0.4", "version": "0.2.1"}
  let v030 = %*{"ok": true, "line": "v0.4", "version": "0.3.0"}
  let a = proverFits(rc3Module, LineV04)
  check(not a.ok and a.want == "lez_msig_v04_module 0.3.x (LEZ v0.4.1)", "a 0.2.x health with no version is refused, naming 0.3.x: " & a.want)
  check(not proverFits(v021, LineV04).ok, "one reporting 0.2.1 is refused")
  check(proverFits(v030, LineV04).ok and proverFits(%*{"ok": true, "line": "v0.4", "version": "0.3.7"}, LineV04).ok, "0.3.x fits")
  check(not proverFits(%*{"ok": true, "line": "v0.4", "version": "0.4.0"}, LineV04).ok, "a later minor is not assumed to fit")

if fails > 0:
  echo fails, " failed"
  quit(1)
echo "msig_zone_line_test: all passed"
