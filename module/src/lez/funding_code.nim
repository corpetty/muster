## A LEZ funding code (exo-dc66): what a person hands over to be paid native LEZ at an account no
## one has used yet. LEZ v0.4.1 credits such an account only when the sender names its 33-byte
## initial key, and the key names the account (keys04.nim). The code carries both, so one that was
## cut short or altered is refused: its account is no longer the one its key names.
##
##   muster:lez/<account id, base58>/<initial key, 66 hex>
##
## Both are public. Pure.

import std/strutils
import ./tx as leztx
import ./keys04

const FundingPrefix* = "muster:lez/"

type FundingCodeError* = object of ValueError

proc fundingCode*(initialKey: seq[byte]): string =
  ## The code of the account `initialKey` names.
  let id = accountIdOfKeyState04(initialKey)
  result = FundingPrefix & accountIdToBase58(id) & "/"
  for b in initialKey: result.add toLowerAscii(toHex(b, 2))

proc parseFundingCode*(code: string): tuple[id, key: seq[byte]] =
  ## The account and its initial key; FundingCodeError when the two do not belong together.
  ## Takes the text around it too, as a message copied whole brings; two codes in it are refused.
  var s = ""
  for w in code.splitWhitespace():
    if w.startsWith(FundingPrefix):
      if s.len > 0 and w != s: raise newException(FundingCodeError, "there are two funding codes here: paste one")
      s = w
  if s.len == 0: raise newException(FundingCodeError, "a funding code starts with " & FundingPrefix)
  let parts = s[FundingPrefix.len .. ^1].split('/')
  if parts.len != 2 or parts[1].len != 2 * KeyStateLen or not parts[1].allCharsInSet(HexDigits):
    raise newException(FundingCodeError, "this funding code is incomplete: copy it whole")
  for i in 0 ..< KeyStateLen: result.key.add byte(parseHexInt(parts[1][2*i .. 2*i+1]))
  try:
    result.id = accountIdFromBase58(parts[0])
    if accountIdOfKeyState04(result.key) != result.id:
      raise newException(FundingCodeError, "this funding code was altered: its key names another account")
  except FundingCodeError: raise
  except CatchableError as e: raise newException(FundingCodeError, "not a funding code: " & e.msg)
