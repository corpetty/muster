//! The private posture's executor on LEZ v0.4 (exo-05f): one JSON request in, one JSON answer out,
//! the same surface as v0.3's (`../../host/src/exec.rs`), so Muster's prover seam and the Logos
//! module carry over. What 0.4 adds:
//! - every transaction pays its fee inside its proof, from the group's fee account (D17). A request
//!   carries that account's current note (`feeNote`) beside the multisig's (`pre`), and an answer
//!   carries both new notes (`post`, `feePost`), which Muster seals into the room;
//! - the fee is priced here from the zone's `getFeeState` (`private_reserve`) and paid to its inbox;
//! - an immutable program is proved without naming it (D18), read from the zone on every request;
//! - `topup`: a member's public account funds the fee account. Like `fund`, it is proved here and
//!   signed in the member's own keystore (`sign` → `send`); no key comes here.
//!
//! Which program (D20): since LEZ v0.4.1 the prover embeds ONE guest, which can rotate (D19,
//! `artifacts/msig.bin`). Every request names a program account; its loader header on the zone names
//! the image it runs, which must be this guest's (`wrong-program` otherwise), and the image the private
//! PDA derives from. A request without `rpc` (a derive) takes the guest's image.
//!
//! LEZ v0.4.1: a public payer's signature is bound to the zone (getZoneId) and to the key state its
//! key rotates to, so `fund` and `topup` take `payer` (the account) and `payerNext` (that key state)
//! and answer `zone`; `send` takes `{authData, next}` witnesses. A top-up's fee is declared and paid
//! publicly by its payer; every other fee is paid in the proof, priced at the measured size.
//!
//! Requests (hex lowercase, no 0x; amounts and nonces as decimal strings):
//!   {"mode":"derive","program","gms","createKey","rpc"?} → {"account","feeAccount","image","rotates"}: with
//!       rpc, the program's image is read from the zone (once per program); rotates says whether that
//!       program can rotate (D19)
//!   {"mode":"exec","rpc","program","gms","createKey","pre"|null,"feeNote","op","recipients"?}
//!       → {"hash","post","feePost","account","root","fee","proveMs"}: proved and sent. recipients
//!         are private payees (lee_core::Recipient, borsh hex): a payment to one of their addresses
//!         is sealed to it and published, for it alone to claim; any other payee is public.
//!   {"mode":"fund","rpc","program","gms","createKey","pre","feeNote","payer","payerNext","payerNonce","amount"}
//!       → {"sign","zone","message","proof","post","feePost","account","root","fee","proveMs"}: not sent.
//!   {"mode":"topup","rpc","program","gms","createKey","feeNote"|null,"payer","payerNext","payerNonce","amount"}
//!       → {"sign","zone","message","proof","feePost","feeAccount","root","fee","proveMs"}: not sent; the
//!         payer declares and pays the fee publicly (fee: its cap), the fee account receives `amount`.
//!   exec's Create registers the vault's recovery binding, so anyone can pay its address publicly;
//!   exec's "collect" ([positions]) collects such deposits in the same proof (→ "collected"), and
//!   "collectFrom" (a cursor) collects every one from there, up to 4, answering "inboundNext".
//!   {"mode":"inbound","rpc","program","gms","createKey","from"?}
//!       → {"deposits":[{"position","amount","from"}],"next"}: payments to the vault from outside.
//!   {"mode":"scan","rpc","program","gms","createKey","from"?}
//!       → {"found","post","block","hash","feeFound","feePost","scanned","inboundNext"}: the newest
//!         notes on chain, and the deposits' cursor (the first deposit no block collected).
//!   {"mode":"send","rpc","message","proof","witnesses":[{"authData","next"}]} → {"hash"}
//! D19's rotation (exo-3dc), only at a program that can rotate; `next` names the successor
//! {"gms","createKey"}, a new group secret and a new create key, which the request's members hold:
//!   {"mode":"feeSweep","rpc","program","gms","createKey","feeNote","next":{…,"feeNote"?}}
//!       → {"hash","feePost" (the successor's fee note),"oldFeePost","feeAccount","swept","root","fee","proveMs"}:
//!         the old fee account's whole balance into the successor's, which pays this fee out of it
//!   {"mode":"rotate","rpc","program","gms","createKey","pre","feeNote","op","next":{…,"feeNote"?}}
//!       → {"hash","post" (the retired record's note),"successorPost" (the successor's note 0),"feePost"
//!         (the successor's fee note),"account","successor","successorFeeAccount","root","fee","proveMs",
//!         "feeSweep"?}: op is an Execute or ExecuteQueued of an approved Rotate naming `next`. Without
//!         next.feeNote the old fee account is swept first (feeSweep), and the rotation waits for the
//!         zone to include it; if the rotation then fails, the answer is {"error","detail","feeSweep"},
//!         so the successor's fee note is not lost. feeSweep.included says whether the zone included
//!         the sweep: false when it was sent but not seen within MSIG_WAIT_S, and then its notes
//!         are not known to be on chain
//!   {"mode":"sweep","rpc","program","gms","createKey","pre" (the retired note),"collectFrom"?,
//!    "next":{…,"pre","feeNote"}}
//!       → {"hash","post","successorPost","feePost","swept","collected","inboundNext",…}: what reached the
//!         retired vault (in its note, or paid to its address from outside, from collectFrom), forwarded
//!         to the successor; {"error":"refused","detail":"nothing-to-sweep: …"} when nothing did
//! Errors: {"error":"refused"|"failed","detail"}; a program refusal names its MsigError code and is
//! found at proving time, before anything is sent or paid (RFP U.7).

use std::collections::HashMap;
use std::time::Instant;

use common::transaction::LeeTransaction;
use key_protocol::key_management::group_key_holder::GroupKeyHolder;
use lee::{
    privacy_preserving_transaction::{
        circuit::Proof, message::Message as PpMessage, PrivacyPreservingTransaction,
    },
    Recipient,
};
use lee_core::{
    account::{Account, AccountId, Actor, ActorState},
    program::{immutable_mirror_commitment, ProgramHeader, PROGRAM_LOADER_ACCOUNT_ID},
    Commitment, MembershipProof,
};
use msig_core::Instruction;
use sequencer_service_rpc::{RpcClient as _, SequencerClient, SequencerClientBuilder};
use serde_json::{json, Value};

use std::sync::{Mutex, OnceLock};

use lee::{program::Program, ProgramId};
use msig_core::{Action, Stored};

use lee::public_transaction::WitnessEntry;
use lee_core::signing_key::SigningKeyState;
use program_loader_core::LoaderActorState;

use crate::{fee_inbox, private_fee_bound, program, vault_balance, Msig, PrivateFee, Proven};

fn h32(v: &Value, k: &str) -> Result<[u8; 32], String> {
    let s = v.get(k).and_then(Value::as_str).ok_or(format!("missing {k}"))?;
    let b = hex::decode(s).map_err(|e| format!("{k}: {e}"))?;
    b.try_into().map_err(|_| format!("{k} is not 32 bytes"))
}

fn bytes(v: &Value, k: &str) -> Result<Option<Vec<u8>>, String> {
    match v.get(k) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => hex::decode(s).map(Some).map_err(|e| format!("{k}: {e}")),
        _ => Err(format!("{k} is not hex")),
    }
}

fn account(v: &Value, k: &str) -> Result<Option<Account>, String> {
    bytes(v, k)?.map(|b| borsh::from_slice(&b).map_err(|e| format!("{k}: {e}"))).transpose()
}

fn num(v: &Value, k: &str) -> Result<u128, String> {
    v.get(k).and_then(Value::as_str).ok_or(format!("missing {k}"))?.parse().map_err(|e| format!("{k}: {e}"))
}

fn hexb(a: &impl borsh::BorshSerialize) -> String {
    hex::encode(borsh::to_vec(a).expect("borsh"))
}

fn id_hex(a: &AccountId) -> String {
    hex::encode(a.as_ref() as &[u8])
}

/// The image this prover proves for: its one embedded guest's (D20 since LEZ v0.4.1). Read once.
fn image() -> &'static ProgramId {
    static ID: OnceLock<ProgramId> = OnceLock::new();
    ID.get_or_init(|| program().id())
}

/// The guest that runs `image`, if this prover embeds it: an image it does not know is refused
/// (`wrong-program`), since it cannot prove for a program it does not hold.
fn guest_for(image: &ProgramId) -> Result<Program, String> {
    if image == self::image() {
        Ok(program())
    } else {
        Err(format!("wrong-program: the program's image ({}) is not this prover's guest ({})",
                    image_hex(image), image_hex(self::image())))
    }
}

/// Whether a program of this image can rotate (D19): this prover's guest can. The rc3 line's
/// deployed program could not, and an image this prover does not embed it cannot prove for at all,
/// so either reads as no: its members move it by migration (D11).
pub fn rotates(image: &ProgramId) -> bool {
    image == self::image()
}

/// An image id as risc0 prints it: its words little-endian, hex.
pub fn image_hex(image: &ProgramId) -> String {
    image.iter().flat_map(|w| w.to_le_bytes()).map(|b| format!("{b:02x}")).collect()
}

/// The program's loader header on the zone: which image it runs, and whether it is immutable.
async fn header_of(c: &SequencerClient, program_id: AccountId) -> Result<ProgramHeader, String> {
    let loader = c.get_account(program_id).await.map_err(|e| format!("getAccount(program): {e}"))?
        .ok_or("the program is not deployed on this zone")?;
    <ProgramHeader as LoaderActorState>::from_loader_actor_state(loader.data.actor_state(PROGRAM_LOADER_ACCOUNT_ID).as_ref())
        .ok_or_else(|| "the program's account holds no loader header".to_string())
}

/// A program's image, read from the zone once: a program id names one image for good.
async fn image_on(c: &SequencerClient, rpc: &str, program_id: AccountId) -> Result<ProgramId, String> {
    static SEEN: OnceLock<Mutex<HashMap<(String, AccountId), ProgramId>>> = OnceLock::new();
    let seen = SEEN.get_or_init(|| Mutex::new(HashMap::new()));
    let key = (rpc.to_string(), program_id);
    if let Some(i) = seen.lock().unwrap().get(&key) {
        return Ok(*i);
    }
    let image = header_of(c, program_id).await?.image_id;
    seen.lock().unwrap().insert(key, image);
    Ok(image)
}

fn msig_of(req: &Value, image: &ProgramId, guest: Program) -> Result<Msig, String> {
    let group = GroupKeyHolder::from_gms(h32(req, "gms")?);
    Ok(Msig::private(AccountId::new(h32(req, "program")?), image, h32(req, "createKey")?, &group).with_guest(guest))
}

/// D19: the successor a rotation, a fee sweep or a sweep names, `next` {gms, createKey}: the same
/// program, a new group secret and a new create key.
fn next_of(req: &Value, image: &ProgramId, guest: Program) -> Result<(Msig, Value), String> {
    let n = req.get("next").filter(|n| n.is_object()).ok_or("missing next: the successor's {gms, createKey}")?.clone();
    let group = GroupKeyHolder::from_gms(h32(&n, "gms")?);
    let m = Msig::private(AccountId::new(h32(req, "program")?), image, h32(&n, "createKey")?, &group).with_guest(guest);
    Ok((m, n))
}

fn client(req: &Value) -> Result<SequencerClient, String> {
    let rpc = req.get("rpc").and_then(Value::as_str).ok_or("missing rpc")?;
    SequencerClientBuilder::default().build(rpc).map_err(|e| e.to_string())
}

/// D18: an immutable program is proved without naming it, against its header's mirror commitment.
/// None for a mutable program, which is proved named.
async fn mirror(c: &SequencerClient, program_id: AccountId, header: &ProgramHeader)
    -> Result<Option<(ProgramHeader, MembershipProof)>, String> {
    if !header.immutable {
        return Ok(None);
    }
    let (proofs, _, _) = c.get_proofs_and_root(vec![immutable_mirror_commitment(program_id, header)], vec![]).await
        .map_err(|e| format!("getProofsAndRoot(mirror): {e}"))?;
    let proof = proofs.into_iter().next().flatten().ok_or("the zone holds no mirror commitment for the program")?;
    Ok(Some((*header, proof)))
}

fn undisclosed(m: Msig, mirror: &Option<(ProgramHeader, MembershipProof)>) -> Msig {
    match mirror {
        Some((h, p)) => m.with_undisclosed(*h, p.clone()),
        None => m,
    }
}

/// Membership proofs for the notes, all under one root; the root is an external read Muster
/// records (invariant 10).
async fn proofs(c: &SequencerClient, notes: &[(AccountId, &Account)]) -> Result<(Vec<MembershipProof>, String), String> {
    let commitments = notes.iter().map(|(id, a)| Commitment::new(id, a)).collect();
    let (proofs, _, root) = c.get_proofs_and_root(commitments, vec![]).await.map_err(|e| format!("getProofsAndRoot: {e}"))?;
    let proofs = proofs.into_iter().collect::<Option<Vec<_>>>()
        .ok_or("stale-note: the chain holds no commitment for a note; it is stale or was never sent")?;
    Ok((proofs, hexb(&root)))
}

async fn states(c: &SequencerClient, ids: &[AccountId]) -> Result<HashMap<Actor, ActorState>, String> {
    actor_states(c, &ids.iter().map(|id| Actor::native_balance(*id)).collect::<Vec<_>>()).await
}

/// Each actor's state as the zone holds it: its account's state under that program (a native
/// balance, or a called program's state at one of a Call's rows). An account no one has used is
/// empty.
async fn actor_states(c: &SequencerClient, actors: &[Actor]) -> Result<HashMap<Actor, ActorState>, String> {
    let mut out = HashMap::new();
    for x in actors {
        let a = c.get_account(x.account_id).await.map_err(|e| format!("getAccount: {e}"))?.unwrap_or_default();
        out.insert(x.clone(), a.data.actor_state(x.program_account_id).clone());
    }
    Ok(out)
}

/// The next block's highest base fees (exec, stor), which every private fee here is priced at.
async fn pricing(c: &SequencerClient) -> Result<(u64, u64), String> {
    let q = c.get_fee_state().await.map_err(|e| format!("getFeeState: {e}"))?;
    Ok((q.next_base_fee_exec_ceiling, q.next_base_fee_stor_ceiling))
}

/// A private transaction's fee at most, at these base fees, before it is measured: what a fee
/// account must hold to pay it (`fee-too-low`). The proof pays the measured fee (`Proven::fee`),
/// which never exceeds this: a transaction metering past its bounds is refused (`fee-over-bound`).
fn bound(exec: u64, stor: u64) -> u128 {
    private_fee_bound(exec, stor)
}

async fn send(c: &SequencerClient, tx: PrivacyPreservingTransaction) -> Result<String, String> {
    let h = c.send_transaction(LeeTransaction::PrivacyPreserving(tx)).await.map_err(|e| format!("sendTransaction: {e}"))?;
    Ok(hex::encode(h.as_ref() as &[u8]))
}

fn proved(e: lee::error::LeeError) -> String {
    format!("the program refused it while proving: {e:?}")
}

/// The unsigned answer of a deposit or top-up: what the payer signs, and what `send` carries back.
/// LEZ v0.4.1 binds a signature to the zone and to the key the payer rotates to (`payerNext`, the
/// hex of its 33-byte key state, from the payer's own keystore), so the request names it.
fn unsigned(p: &Proven, zone: &[u8; 32], req: &Value) -> Result<Value, String> {
    let next = key_state(req, "payerNext")?;
    Ok(json!({"sign": hex::encode(p.hash(zone, &[next])), "message": hexb(&p.message), "proof": hexb(&p.proof),
              "zone": hex::encode(zone)}))
}

async fn run(req: Value) -> Result<Value, String> {
    let mode = req.get("mode").and_then(Value::as_str).unwrap_or("exec");
    if mode == "send" {
        return send_signed(&req).await;
    }
    let program_id = AccountId::new(h32(&req, "program")?);
    if mode == "derive" {
        // with an rpc, the program's own image (D19: the deployed one, or the next); else the deployed
        let image = match req.get("rpc").and_then(Value::as_str) {
            Some(rpc) => image_on(&client(&req)?, rpc, program_id).await?,
            None => *image(),
        };
        let m = msig_of(&req, &image, guest_for(&image)?)?;
        return Ok(json!({"account": id_hex(&m.account()), "feeAccount": id_hex(&m.fee_account().expect("private")),
                         "image": image_hex(&image), "rotates": rotates(&image)}));
    }
    let c = client(&req)?;
    let header = header_of(&c, program_id).await?;
    let guest = guest_for(&header.image_id)?;
    let m = msig_of(&req, &header.image_id, guest.clone())?;
    let a = m.account();
    let fee_id = m.fee_account().expect("private");
    if mode == "scan" {
        return scan(&req, &c, &m).await;
    }
    if mode == "inbound" {
        return inbound(&req, &c, &m).await;
    }
    let mirror = mirror(&c, program_id, &header).await?;
    let m = undisclosed(m, &mirror);
    if matches!(mode, "feeSweep" | "rotate" | "sweep") {
        if !rotates(&header.image_id) {
            return Err(format!("rotation-unsupported: this multisig's program (image {}) predates rotation (D19): \
                                its members move it by migration (D11): a new multisig, then a transfer",
                               image_hex(&header.image_id)));
        }
        let (next, n) = next_of(&req, &header.image_id, guest)?;
        let next = undisclosed(next, &mirror);
        return match mode {
            "feeSweep" => fee_sweep(&req, &n, &c, &m, &next).await,
            "rotate" => rotate(&req, &n, &c, &m, &next).await,
            _ => sweep(&req, &n, &c, &m, &next).await,
        };
    }
    let fee_note = account(&req, "feeNote")?;
    let inbox = fee_inbox();
    let (exec, stor) = pricing(&c).await?;
    let m = m.with_fee_pricing(exec, stor);
    let amount_fee = bound(exec, stor);
    if mode == "topup" {
        let payer = AccountId::new(h32(&req, "payer")?);
        let (pre, root) = match &fee_note {
            None => (None, String::new()),
            Some(n) => {
                let (p, root) = proofs(&c, &[(fee_id, n)]).await?;
                (Some((n.clone(), p.into_iter().next().unwrap())), root)
            }
        };
        let st = states(&c, &[payer, inbox]).await?;
        let t = Instant::now();
        let p = m.top_up_fee_tx(payer, num(&req, "payerNonce")?, num(&req, "amount")?, pre, st).map_err(proved)?;
        let mut out = unsigned(&p, &zone(&c).await?, &req)?;
        out["feePost"] = json!(hexb(p.fee_post.as_ref().ok_or("the fee account's new note does not decrypt")?));
        out["feeAccount"] = json!(id_hex(&fee_id));
        out["root"] = json!(root);
        out["fee"] = json!(p.fee.to_string());
        out["proveMs"] = json!(t.elapsed().as_millis());
        return Ok(out);
    }
    let fee_note = fee_note.ok_or("missing feeNote: the group's fee account has no funds yet (topup)")?;
    let pre = account(&req, "pre")?;
    let mut notes = vec![(fee_id, &fee_note)];
    if let Some(n) = &pre {
        notes.push((a, n));
    }
    let (mut ps, root) = proofs(&c, &notes).await?;
    let pre = pre.map(|n| (n, ps.pop().unwrap()));
    let fee = PrivateFee { note: fee_note.clone(), proof: ps.pop().unwrap(), amount: amount_fee, inbox };
    let t = Instant::now();
    match mode {
        "exec" => {
            let op: Instruction = borsh::from_slice(&bytes(&req, "op")?.ok_or("missing op")?).map_err(|e| format!("op: {e}"))?;
            // D19: a rotation and a sweep touch two multisigs, and prove with their own modes
            if matches!(op, Instruction::Sweep) || rotation_of(&op).is_some() {
                return Err("a rotation proves with mode rotate, and a sweep with mode sweep (D19)".into());
            }
            // private payees: each credit to one of their addresses is sealed to it, not declared
            let mut seals: Vec<Recipient> = vec![];
            for r in req.get("recipients").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]) {
                let b = hex::decode(r.as_str().ok_or("a recipient is hex")?).map_err(|e| format!("recipient: {e}"))?;
                seals.push(borsh::from_slice(&b).map_err(|e| format!("recipient: {e}"))?);
            }
            // every public actor the proof declares, as the zone holds it: the fee inbox, and what the
            // outflow touches (a payee's balance; a Call's rows other than the vault, exo-0db), less a
            // payee sealed to privately
            let sealed: Vec<AccountId> = seals.iter().map(Recipient::address).collect();
            let mut actors = vec![Actor::native_balance(inbox)];
            actors.extend(m.private_public_actors(&op).into_iter().filter(|x| !sealed.contains(&x.account_id)));
            let st = actor_states(&c, &actors).await?;
            // the vault's recovery binding at Create, so anyone can pay its address from a public
            // account; and the deposits the caller asks to collect (positions from `inbound`)
            let recoveries = if matches!(op, Instruction::Create { .. }) { vec![m.vault_binding()] } else { vec![] };
            let mut claims = vec![];
            let mut collected = vec![];
            let mut positions: Vec<u64> = vec![];
            for pos in req.get("collect").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]) {
                positions.push(pos.as_str().and_then(|x| x.parse::<u64>().ok()).ok_or("collect lists positions as decimal strings")?);
            }
            // collectFrom: the room's cursor into the publication stream. Every deposit to the vault
            // from there is collected, up to MAX_COLLECT per transaction (a private transaction holds
            // at most 8 private actions), and the answer's inboundNext is the cursor to keep.
            let mut inbound_next: Option<u64> = None;
            if let Some(from) = req.get("collectFrom").and_then(Value::as_str).and_then(|x| x.parse::<u64>().ok()) {
                let (found, next) = deposits_from(&c, &m, from, MAX_COLLECT).await?;
                positions.extend(found);
                inbound_next = Some(next);
            }
            for pos in positions {
                let body = deposit_at(&c, &m, pos).await?;
                let path = c.get_message_path(pos).await.map_err(|e| format!("getMessagePath: {e}"))?
                    .ok_or(format!("no path for position {pos}"))?;
                claims.push(m.claim(body, path));
                collected.push(pos.to_string());
            }
            let extras = crate::Extras { seals, recoveries, claims };
            let p = m.private_tx_with(op, pre, Some(fee), st, extras).map_err(proved)?;
            let prove_ms = t.elapsed().as_millis();
            let post = p.post.clone().ok_or("the proof's notes do not decrypt to the multisig's account")?;
            let fee_post = p.fee_post.clone().ok_or("the fee account's new note does not decrypt")?;
            let hash = send(&c, p.signed(&[0; 32], &[])).await?;
            let mut out = json!({"hash": hash, "post": hexb(&post), "feePost": hexb(&fee_post), "account": id_hex(&a),
                      "root": root, "fee": p.fee.to_string(), "proveMs": prove_ms, "collected": collected});
            if let Some(n) = inbound_next {
                out["inboundNext"] = json!(n.to_string());
            }
            Ok(out)
        }
        "fund" => {
            let pre = pre.ok_or("fund needs the multisig's current note")?;
            let payer = AccountId::new(h32(&req, "payer")?);
            let st = states(&c, &[payer, inbox]).await?;
            let p = m.deposit_tx(payer, num(&req, "payerNonce")?, num(&req, "amount")?, Some(pre), Some(fee), st).map_err(proved)?;
            let mut out = unsigned(&p, &zone(&c).await?, &req)?;
            out["post"] = json!(hexb(p.post.as_ref().ok_or("the deposit's notes do not decrypt to the multisig's account")?));
            out["feePost"] = json!(hexb(p.fee_post.as_ref().ok_or("the fee account's new note does not decrypt")?));
            out["account"] = json!(id_hex(&a));
            out["root"] = json!(root);
            out["fee"] = json!(p.fee.to_string());
            out["proveMs"] = json!(t.elapsed().as_millis());
            Ok(out)
        }
        other => Err(format!("unknown mode {other}")),
    }
}

/// The Rotate an Execute or ExecuteQueued carries: its successor's create key and account.
fn rotation_of(op: &Instruction) -> Option<(msig_core::Key, msig_core::Key)> {
    match op {
        Instruction::Execute { proposal, .. } | Instruction::ExecuteQueued { proposal, .. } => match &proposal.action {
            Action::Rotate { create_key, successor, .. } => Some((*create_key, *successor)),
            _ => None,
        },
        _ => None,
    }
}

/// D19: the old fee account's whole balance into the successor's, which pays this transaction's fee
/// out of the credit. Proved here; the caller sends it.
async fn fee_sweep_proved(c: &SequencerClient, m: &Msig, next: &Msig, old_note: &Account, next_note: Option<Account>)
    -> Result<(Proven, String, u128, u128), String> {
    let (old_id, next_id) = (m.fee_account().expect("private"), next.fee_account().expect("private"));
    let amount = vault_balance(old_note);
    let (exec, stor) = pricing(c).await?;
    let fee = bound(exec, stor);
    if amount <= fee {
        return Err(format!("fee-too-low: the fee account holds {amount}, no more than the {fee} its sweep pays: \
                            top up the successor's fee account instead"));
    }
    let mut notes = vec![(old_id, old_note)];
    if let Some(n) = &next_note {
        notes.push((next_id, n));
    }
    let (mut ps, root) = proofs(c, &notes).await?;
    let next_pre = next_note.map(|n| (n, ps.pop().unwrap()));
    let old = (old_note.clone(), ps.pop().unwrap());
    let st = states(c, &[fee_inbox()]).await?;
    let p = next.clone().with_fee_pricing(exec, stor).fee_sweep_tx(m, old, amount, next_pre, fee, fee_inbox(), st).map_err(proved)?;
    let fee = p.fee;
    Ok((p, root, amount, fee))
}

async fn fee_sweep(req: &Value, n: &Value, c: &SequencerClient, m: &Msig, next: &Msig) -> Result<Value, String> {
    let old_note = account(req, "feeNote")?.ok_or("missing feeNote: the old fee account's note")?;
    let t = Instant::now();
    let (p, root, amount, fee) = fee_sweep_proved(c, m, next, &old_note, account(n, "feeNote")?).await?;
    let prove_ms = t.elapsed().as_millis();
    let fee_post = p.fee_post.clone().ok_or("the successor's fee note does not decrypt")?;
    let old_post = p.fee_note_of(m).ok_or("the old fee account's new note does not decrypt")?;
    let hash = send(c, p.signed(&[0; 32], &[])).await?;
    Ok(json!({"hash": hash, "feePost": hexb(&fee_post), "oldFeePost": hexb(&old_post),
              "feeAccount": id_hex(&next.fee_account().expect("private")), "swept": amount.to_string(),
              "root": root, "fee": fee.to_string(), "proveMs": prove_ms}))
}

/// Until the zone holds `note`'s commitment for `id`: the transaction that made it was included.
async fn included(c: &SequencerClient, id: AccountId, note: &Account) -> Result<(), String> {
    let wait = std::env::var("MSIG_WAIT_S").ok().and_then(|v| v.parse::<u64>().ok()).unwrap_or(600);
    let until = Instant::now() + std::time::Duration::from_secs(wait);
    loop {
        let (ps, _, _) = c.get_proofs_and_root(vec![Commitment::new(&id, note)], vec![]).await
            .map_err(|e| format!("getProofsAndRoot: {e}"))?;
        if ps.into_iter().next().flatten().is_some() {
            return Ok(());
        }
        if Instant::now() > until {
            return Err(format!("the fee sweep was sent but not included within {wait} s"));
        }
        tokio::time::sleep(std::time::Duration::from_secs(2)).await;
    }
}

async fn rotate(req: &Value, n: &Value, c: &SequencerClient, m: &Msig, next: &Msig) -> Result<Value, String> {
    let op: Instruction = borsh::from_slice(&bytes(req, "op")?.ok_or("missing op")?).map_err(|e| format!("op: {e}"))?;
    let (ck2, successor) = rotation_of(&op).ok_or("op is not an Execute or ExecuteQueued of a Rotate")?;
    if ck2 != next.create_key || successor != next.key() {
        return Err("wrong-successor: the rotation names another successor than next's group secret and create key derive".into());
    }
    let pre = account(req, "pre")?.ok_or("missing pre: the multisig's current note")?;
    let t = Instant::now();
    // the old fee account first, unless the successor's already holds its balance (a retry)
    let mut swept = Value::Null;
    let next_fee = match account(n, "feeNote")? {
        Some(f) => f,
        None => {
            let old_fee = account(req, "feeNote")?.ok_or("missing feeNote: the old fee account's note")?;
            let (p, _, amount, _) = fee_sweep_proved(c, m, next, &old_fee, None).await?;
            let fee_post = p.fee_post.clone().ok_or("the successor's fee note does not decrypt")?;
            let old_post = p.fee_note_of(m).ok_or("the old fee account's new note does not decrypt")?;
            let hash = send(c, p.signed(&[0; 32], &[])).await?;
            swept = json!({"hash": hash, "feePost": hexb(&fee_post), "oldFeePost": hexb(&old_post), "swept": amount.to_string(),
                           "included": false});
            if let Err(e) = included(c, next.fee_account().expect("private"), &fee_post).await {
                // sent, not seen included: its notes may never be on chain, so a caller must not learn them
                return Ok(json!({"error": "failed", "detail": e, "feeSweep": swept}));
            }
            swept["included"] = json!(true);
            fee_post
        }
    };
    let answer = async {
        let (mut ps, root) = proofs(c, &[(next.fee_account().expect("private"), &next_fee), (m.account(), &pre)]).await?;
        let pre = (pre.clone(), ps.pop().unwrap());
        let (exec, stor) = pricing(c).await?;
        let fee = PrivateFee { note: next_fee.clone(), proof: ps.pop().unwrap(), amount: bound(exec, stor), inbox: fee_inbox() };
        let st = states(c, &[fee_inbox()]).await?;
        let p = m.clone().with_fee_pricing(exec, stor).rotate_tx(next, op, pre, Some(fee), st).map_err(proved)?;
        let amount = p.fee;
        let prove_ms = t.elapsed().as_millis();
        let post = p.post.clone().ok_or("the old vault's retired note does not decrypt")?;
        let succ = p.note_of(next).ok_or("the successor's note does not decrypt")?;
        let fee_post = p.fee_post.clone().ok_or("the successor's fee note does not decrypt")?;
        let hash = send(c, p.signed(&[0; 32], &[])).await?;
        Ok::<Value, String>(json!({"hash": hash, "post": hexb(&post), "successorPost": hexb(&succ), "feePost": hexb(&fee_post),
                                   "account": id_hex(&m.account()), "successor": id_hex(&next.account()),
                                   "successorFeeAccount": id_hex(&next.fee_account().expect("private")),
                                   "root": root, "fee": amount.to_string(), "proveMs": prove_ms}))
    }
    .await;
    match answer {
        Ok(mut a) => {
            if !swept.is_null() {
                a["feeSweep"] = swept;
            }
            Ok(a)
        }
        // the fee sweep landed and the rotation did not: answer the successor's fee note with the error
        Err(e) if !swept.is_null() => {
            let refused = REFUSALS.iter().any(|x| e.contains(x));
            Ok(json!({"error": if refused { "refused" } else { "failed" }, "detail": e, "feeSweep": swept}))
        }
        Err(e) => Err(e),
    }
}

async fn sweep(req: &Value, n: &Value, c: &SequencerClient, m: &Msig, next: &Msig) -> Result<Value, String> {
    let pre = account(req, "pre")?.ok_or("missing pre: the retired vault's note")?;
    match m.stored_of(&pre) {
        Some(Stored::Retired(r)) if r.successor == next.key() => {}
        Some(Stored::Retired(_)) => return Err("wrong-successor: the retired vault names another successor".into()),
        _ => return Err("not-retired: the note is not a retired vault's".into()),
    }
    let next_pre = account(n, "pre")?.ok_or("missing next.pre: the successor's note")?;
    let next_fee = account(n, "feeNote")?.ok_or("missing next.feeNote: the successor's fee note")?;
    // deposits paid to the retired address from outside the group, from the room's cursor
    let mut claims = vec![];
    let mut collected = vec![];
    let mut inbound_next: Option<u64> = None;
    if let Some(from) = req.get("collectFrom").and_then(Value::as_str).and_then(|x| x.parse::<u64>().ok()) {
        let (found, next_pos) = deposits_from(c, m, from, MAX_COLLECT).await?;
        inbound_next = Some(next_pos);
        for pos in found {
            let body = deposit_at(c, m, pos).await?;
            let path = c.get_message_path(pos).await.map_err(|e| format!("getMessagePath: {e}"))?
                .ok_or(format!("no path for position {pos}"))?;
            claims.push(m.claim(body, path));
            collected.push(pos.to_string());
        }
    }
    if vault_balance(&pre) == 0 && claims.is_empty() {
        let mut out = json!({"error": "refused",
                             "detail": "nothing-to-sweep: the retired vault holds nothing, and nothing was paid to its address"});
        if let Some(x) = inbound_next {
            out["inboundNext"] = json!(x.to_string());
        }
        return Ok(out);
    }
    let (next_id, next_fee_id) = (next.account(), next.fee_account().expect("private"));
    let (mut ps, root) = proofs(c, &[(next_fee_id, &next_fee), (m.account(), &pre), (next_id, &next_pre)]).await?;
    let next_pre_p = (next_pre.clone(), ps.pop().unwrap());
    let pre_p = (pre.clone(), ps.pop().unwrap());
    let (exec, stor) = pricing(c).await?;
    let fee = PrivateFee { note: next_fee, proof: ps.pop().unwrap(), amount: bound(exec, stor), inbox: fee_inbox() };
    let st = states(c, &[fee_inbox()]).await?;
    let t = Instant::now();
    let p = m.clone().with_fee_pricing(exec, stor).sweep_tx_collecting(next, pre_p, next_pre_p, Some(fee), st, claims).map_err(proved)?;
    let amount = p.fee;
    let prove_ms = t.elapsed().as_millis();
    let post = p.post.clone().ok_or("the retired vault's note does not decrypt")?;
    let succ = p.note_of(next).ok_or("the successor's note does not decrypt")?;
    let fee_post = p.fee_post.clone().ok_or("the successor's fee note does not decrypt")?;
    let swept = vault_balance(&succ).saturating_sub(vault_balance(&next_pre));
    let hash = send(c, p.signed(&[0; 32], &[])).await?;
    let mut out = json!({"hash": hash, "post": hexb(&post), "successorPost": hexb(&succ), "feePost": hexb(&fee_post),
                         "account": id_hex(&m.account()), "successor": id_hex(&next_id), "swept": swept.to_string(),
                         "collected": collected, "root": root, "fee": amount.to_string(), "proveMs": prove_ms});
    if let Some(x) = inbound_next {
        out["inboundNext"] = json!(x.to_string());
    }
    Ok(out)
}

/// The newest notes of the multisig and of its fee account, read from the chain with the group's
/// viewing keys: every privacy-preserving transaction from `from` (default 1) to the tip. A later
/// note supersedes an earlier, since each spends the one before.
async fn scan(req: &Value, c: &SequencerClient, m: &Msig) -> Result<Value, String> {
    const STEP: u64 = 100;
    let tip = c.get_last_block_id().await.map_err(|e| format!("getLastBlockId: {e}"))?;
    let mut at: u64 = req.get("from").and_then(Value::as_str).and_then(|s| s.parse().ok()).unwrap_or(1).max(1);
    let (mut found, mut fee): (Option<(Account, u64, String)>, Option<Account>) = (None, None);
    let mut spent = std::collections::HashSet::new();
    while at <= tip {
        let end = (at + STEP - 1).min(tip);
        let blocks = c.get_block_range(at, end).await.map_err(|e| format!("getBlockRange {at}..{end}: {e}"))?;
        for b in blocks {
            for tx in &b.body.transactions {
                if let LeeTransaction::PrivacyPreserving(pp) = tx {
                    let actions = &pp.message().execution.private_actions;
                    spent.extend(actions.iter().map(|x| x.nullifier));
                    if let Some(a) = m.decrypt(actions) {
                        found = Some((a, b.header.block_id, hex::encode(tx.hash().as_ref() as &[u8])));
                    }
                    if let Some(f) = m.decrypt_fee(actions) {
                        fee = Some(f);
                    }
                }
            }
        }
        at = end + 1;
    }
    // the deposits' cursor, for a member whose room lost it with the note: the first deposit to
    // the vault whose claim nullifier no block holds, else the stream's end
    let mut inbound_next: Option<u64> = None;
    let mut at = 0u64;
    'stream: loop {
        let page = c.get_publications(at, 256).await.map_err(|e| format!("getPublications: {e}"))?;
        let Some((last, _)) = page.publications.last() else { break };
        let end = last + 1;
        for (pos, p) in &page.publications {
            if m.inbound(p, &page.recovery_bindings).is_some() && !m.deposit_nullifier(p, *pos).is_some_and(|n| spent.contains(&n)) {
                inbound_next = Some(*pos);
                break 'stream;
            }
        }
        at = end;
    }
    let mut out = json!({"found": found.is_some(), "feeFound": fee.is_some(), "scanned": tip.to_string(),
                         "inboundNext": inbound_next.unwrap_or(at).to_string()});
    if let Some((a, block, hash)) = found {
        out["post"] = json!(hexb(&a));
        out["block"] = json!(block.to_string());
        out["hash"] = json!(hash);
    }
    if let Some(f) = fee {
        out["feePost"] = json!(hexb(&f));
    }
    Ok(out)
}

/// The most deposits one transaction collects: each claim is a private action, and a private
/// transaction holds at most 8 (fee_core MAX_PRIVATE_ACTIONS), the vault and the fee account among them.
const MAX_COLLECT: usize = 4;

/// The positions of deposits to the vault from `from` on, at most `max`, and the cursor after the
/// last one read: past the last collected one when `max` cut the list, else the stream's end.
async fn deposits_from(c: &SequencerClient, m: &Msig, from: u64, max: usize) -> Result<(Vec<u64>, u64), String> {
    let mut at = from;
    let mut found = vec![];
    loop {
        let page = c.get_publications(at, 256).await.map_err(|e| format!("getPublications: {e}"))?;
        let Some((last, _)) = page.publications.last() else { return Ok((found, at)) };
        let end = last + 1;
        for (pos, p) in &page.publications {
            if m.inbound(p, &page.recovery_bindings).is_some() {
                found.push(*pos);
                if found.len() == max {
                    return Ok((found, pos + 1));
                }
            }
        }
        at = end;
    }
}

/// Deposits to the vault from outside the group: every publication from `from` (default 0) addressed
/// to the vault whose recovery opens with the group's keys. Whether one was collected already is
/// the caller's record (a collected one is refused at proving). → {deposits: [{position, amount,
/// from}], next}.
async fn inbound(req: &Value, c: &SequencerClient, m: &Msig) -> Result<Value, String> {
    const PAGE: u64 = 256;
    let mut at: u64 = req.get("from").and_then(Value::as_str).and_then(|s| s.parse().ok()).unwrap_or(0);
    let mut deposits = vec![];
    loop {
        let page = c.get_publications(at, PAGE as _).await.map_err(|e| format!("getPublications: {e}"))?;
        let Some((last, _)) = page.publications.last() else { break };
        let next = last + 1;
        for (pos, p) in &page.publications {
            if let Some(body) = m.inbound(p, &page.recovery_bindings) {
                let amount = match borsh::from_slice::<lee_core::native_token::Message>(&body.message) {
                    Ok(lee_core::native_token::Message::Credit(a)) => a.to_string(),
                    _ => "0".into(),
                };
                deposits.push(json!({"position": pos.to_string(), "amount": amount, "from": id_hex(&body.from.account_id)}));
            }
        }
        at = next;
    }
    Ok(json!({"deposits": deposits, "next": at.to_string()}))
}

/// A proved deposit or top-up, signed by its payer elsewhere, sent. LEZ v0.4.1: a witness is
/// `{authData, next}`, the payer's authentication data (its BIP-340 signature and the key it signs
/// with, after its initial key at nonce 0) and the key state it rotates to; every signature is
/// checked against the message the zone binds it to first.
async fn send_signed(req: &Value) -> Result<Value, String> {
    let c = client(req)?;
    let message: PpMessage = borsh::from_slice(&bytes(req, "message")?.ok_or("missing message")?).map_err(|e| format!("message: {e}"))?;
    let proof: Proof = borsh::from_slice(&bytes(req, "proof")?.ok_or("missing proof")?).map_err(|e| format!("proof: {e}"))?;
    let mut entries = Vec::new();
    for w in req.get("witnesses").and_then(Value::as_array).ok_or("missing witnesses")? {
        let auth_data = bytes(w, "authData")?.ok_or("missing authData")?;
        let next = key_state(w, "next")?;
        entries.push(WitnessEntry { auth_data, next });
    }
    let p = Proven { message, proof, post: None, fee_post: None, actions: vec![], fee: 0, cycles: 0, bytes: 0 };
    let tx = p.with_signatures(&zone(&c).await?, entries)?;
    Ok(json!({"hash": send(&c, tx).await?}))
}

/// A signing key state, as LEZ prints it: the hex of its 33-byte borsh encoding (a key type, then
/// its commitment).
fn key_state(v: &Value, k: &str) -> Result<SigningKeyState, String> {
    let b = bytes(v, k)?.ok_or(format!("missing {k}"))?;
    if b.len() != 33 {
        return Err(format!("{k} is not a 33-byte signing key state"));
    }
    borsh::from_slice(&b).map_err(|e| format!("{k}: {e}"))
}

/// The zone every signature is bound to (LEZ v0.4.1, `getZoneId`).
async fn zone(c: &SequencerClient) -> Result<[u8; 32], String> {
    Ok(c.get_zone_id().await.map_err(|e| format!("getZoneId: {e}"))?.0)
}

/// The deposit to the vault published at `pos`: its body, read with the page's recovery bindings.
async fn deposit_at(c: &SequencerClient, m: &Msig, pos: u64) -> Result<lee_core::program::MessageBody, String> {
    let page = c.get_publications(pos, 1).await.map_err(|e| format!("getPublications: {e}"))?;
    page.publications
        .iter()
        .find(|(p, _)| *p == pos)
        .and_then(|(_, p)| m.inbound(p, &page.recovery_bindings))
        .ok_or(format!("no deposit to this vault at position {pos}"))
}

/// Run one request; never panics on input: a bad request or a refusal is {"error","detail"}.
pub async fn exec_request(req: Value) -> Value {
    match run(req).await {
        Ok(v) => v,
        Err(e) => {
            let refused = REFUSALS.iter().any(|c| e.contains(c));
            json!({"error": if refused { "refused" } else { "failed" }, "detail": e})
        }
    }
}

/// The program's refusal codes (msig_core::MsigError), and the prover's own: a request refused,
/// as opposed to one that failed to reach the chain.
const REFUSALS: &[&str] = &["below-threshold", "stale-epoch", "nonce-spent", "bad-signature", "wrong-account",
    "not-initialised", "needs-queue", "too-early", "expired", "invalid-config", "proposer-did-not-sign", "over-limit",
    "duplicate-signer", "not-a-member", "missing-role", "executor-required", "action-not-allowed", "wrong-rows",
    "wrong-caller", "wrong-program", "stale-note", "retired", "rotation-unsupported", "nothing-to-sweep", "fee-too-low",
    "not-retired", "wrong-successor", "fee-over-bound"];
