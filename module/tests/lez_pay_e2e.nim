## Paying a funding code on a real LEZ v0.4.1 zone (exo-dc66): native LEZ from one member's own
## account to another's, with no CLI between them.
##   1. the first account is funded by the zone's funder, which takes its key from its code;
##   2. it pays an account no one has used: exactly the amount arrives;
##   3. it pays the same account again, in use now: exactly the amount arrives;
##   4. the paid account pays back, its first transaction (nonce 0);
##   5. more than it holds is refused before anything is sent.
##
##   MUSTER_LEZ_VERSION=v0.4.1 infra/lez/localnet.sh
##   MUSTER_LEZ_VERSION=v0.4.1 TEST_ARGS=http://127.0.0.1:3040 module/tests/run-suite.sh e2e lez_pay
## On the testnet: MUSTER_LEZ_E2E_FUND (base units, default 1 LEZ) and MUSTER_LEZ_E2E_WAIT_S.

import std/[os, osproc, strutils, sysrand, times]
import stint
import ../src/crypto/keystore
import ../src/lez/[funding_code, keys04]
import ../src/lez/tx as leztx
import ../src/wallet/[lez_multisig_live, lez_pay]

let url = (if paramCount() > 0: paramStr(1) else: "http://127.0.0.1:3040")
let rpc = newLezRpc(url)
let waitS = parseInt(getEnv("MUSTER_LEZ_E2E_WAIT_S", "180"))
let fund = getEnv("MUSTER_LEZ_E2E_FUND", "1000000000")
const Label = "lez-member/0"

proc fresh(): Keystore =
  var a, b: array[32, byte]
  doAssert urandom(a) and urandom(b)
  newInMemoryKeystore(a, b)
proc codeOf(ks: Keystore): string = fundingCode(ks.lezMemberKeyState04(Label, 0.u128))
proc balance(ks: Keystore): UInt128 = rpc.getAccount04(parseFundingCode(codeOf(ks)).id).balance
proc waitFor(what: string, cond: proc(): bool) =
  let until = epochTime() + float(waitS)
  while not cond():
    doAssert epochTime() < until, "timed out waiting for " & what
    sleep(2000)
proc pay(frm, to: Keystore, amount: UInt128): UInt128 =
  ## Pays and waits for it to land; the fee it cost.
  let mine = balance(frm)
  let p = payFundingCode(rpc, frm, Label, codeOf(to), amount)
  doAssert p.ok, p.error
  waitFor("the payment", proc(): bool = rpc.landed(p))
  doAssert balance(to) == p.payeeBefore + amount, "exactly the amount"
  mine - amount - balance(frm)

let alice = fresh()
let bob = fresh()
let parts = codeOf(alice)[FundingPrefix.len .. ^1].split('/')
let funder = currentSourcePath.parentDir.parentDir.parentDir / "infra/lez/funder.sh"
let (o, rc) = execCmdEx(funder & " --zone " & quoteShell(url) & " fund " & parts[0] & " " & fund & " " & parts[1])
doAssert rc == 0, o[0 ..< min(o.len, 400)]
waitFor("alice's funds", proc(): bool = balance(alice) == parse(fund, UInt128))
echo "1. funded from its code OK"
doAssert rpc.getAccount04(parseFundingCode(codeOf(bob)).id).balance.isZero
let third = parse(fund, UInt128) div 3.u128
echo "2. paid an account no one had used, exactly; fee ", pay(alice, bob, third), " OK"
echo "3. paid it again, in use now, exactly; fee ", pay(alice, bob, 1000.u128), " OK"
echo "4. it paid back, its first transaction; fee ", pay(bob, alice, 2000.u128), " OK"
let before = balance(bob)
let over = payFundingCode(rpc, bob, Label, codeOf(alice), before)
doAssert not over.ok and "holds" in over.error and over.hash == "", over.error
doAssert balance(bob) == before
echo "5. more than it holds with the fee is refused, nothing sent: ", over.error, " OK"
echo "lez_pay_e2e: all passed"
