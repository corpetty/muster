//! Ground truth for muster's Nim port of LEZ v0.4.1 public transactions (module/src/lez/tx.nim
//! `LezMessage4`, module/src/lez/keys04.nim), from LEZ's own crates:
//! - the payer's keys: a public account's secret, its per-nonce Schnorr key (its x-only key and
//!   its 33-byte key state), its account id (from its nonce-0 key) and the key it rotates to;
//! - the message's borsh and hash, the value every signer signs in a zone (bound to every
//!   signer's next key), the signed transaction's bytes and hash, and `LeeTransaction::Public`
//!   as `sendTransaction` carries it.
//! Two messages: a lez-msig Create admitted by PDA evidence, paid by an account at nonce 0 (its
//! witness carries its initial key), and a 2-of-2 payment at nonce 1, each with a fee declaration.
//! Fixed secret; LEZ's signer draws fresh aux randomness, so its witness is written out and the Nim
//! side checks the encoding around it (and its own BIP-340 signature verifies under the same key).
//!   cargo run -p msig_host04 --bin msig_vectors04 > ../../../module/tests/vectors/lez-msig/v04.json

use std::collections::BTreeMap;

use lee::{
    fees::FeeDeclaration,
    signature::{public_account_id, signing_key, PublicAccountSecret, Schnorr, Signer},
    PublicTransaction,
};
use lee_core::{
    account::{AccountId, Nonce},
    signing_key::KeyType,
};
use msig_core::sign::Signer as Approver;
use msig_core::*;
use msig_host04::Msig;

fn h(b: &[u8]) -> String {
    hex::encode(b)
}

fn key_state_hex(secret: &PublicAccountSecret, nonce: u128) -> String {
    h(&borsh::to_vec(&lee::signature::key_state(secret, KeyType::Schnorr, Nonce(nonce))).unwrap())
}

fn vector(m: &Msig, op: Instruction, payer: &PublicAccountSecret, nonce: u128, zone: &[u8; 32]) -> serde_like::Obj {
    let id = public_account_id(payer);
    let fee = FeeDeclaration { payer: id, gas_limit: 2_000_000, tip: 7, max_fee: 134_400_000 };
    let msg = m.public_message(op, BTreeMap::from([(id, Nonce(nonce))]), Some(fee));
    let signer = Signer::new(payer, Nonce(nonce), KeyType::Schnorr, KeyType::Schnorr);
    let next = signer.next();
    let signed = msg.message_with_keys(zone, &[next]);
    let tx = PublicTransaction::new(msg.clone(), lee::public_transaction::WitnessSet::sign(&msg, zone, &[signer]));
    let entry = &tx.witness_set().entries()[0];
    let (_, pk) = signing_key::<Schnorr>(payer, Nonce(nonce));
    let tx_bytes = borsh::to_vec(&tx).unwrap();
    let lee_tx = borsh::to_vec(&common_tx::Public(tx.clone())).unwrap();
    // the message hash every keyed hash starts from: SHA-256 under /LEE/v0.3/Message/Public/
    let plain: [u8; 32] = {
        use sha2::{Digest, Sha256};
        let mut prefix = [0u8; 32];
        prefix[..25].copy_from_slice(b"/LEE/v0.3/Message/Public/");
        Sha256::new().chain_update(prefix).chain_update(msg.to_bytes()).finalize().into()
    };
    serde_like::Obj(vec![
        ("payer", h(id.as_ref())),
        ("nonce", nonce.to_string()),
        ("payerKey", h(pk.value())),
        ("keyState", key_state_hex(payer, nonce)),
        ("next", h(&borsh::to_vec(&next).unwrap())),
        ("message", h(&msg.to_bytes())),
        ("hash", h(&plain)),
        ("signed", h(&signed)),
        ("authData", h(&entry.auth_data)),
        ("tx", h(&tx_bytes)),
        ("txHash", h(&tx.hash())),
        ("leeTx", h(&lee_tx)),
    ])
}

/// LeeTransaction's borsh, without depending on the sequencer's crate: Public is variant 0.
mod common_tx {
    #[derive(borsh::BorshSerialize)]
    pub enum LeeTx {
        Public(lee::PublicTransaction),
    }
    #[allow(non_snake_case)]
    pub fn Public(t: lee::PublicTransaction) -> LeeTx {
        LeeTx::Public(t)
    }
}

mod serde_like {
    pub struct Obj(pub Vec<(&'static str, String)>);
    impl Obj {
        pub fn render(&self, indent: &str) -> String {
            let body: Vec<String> = self.0.iter().map(|(k, v)| format!("{indent}  \"{k}\": \"{v}\"")).collect();
            format!("{{\n{}\n{indent}}}", body.join(",\n"))
        }
    }
}

fn main() {
    let program = AccountId::new([0xa4; 32]);
    let m = Msig::public(program, [0x22; 32]);
    let s: Vec<Approver> = (1..=2u8).map(|i| Approver::from_secret(&[i; 32])).collect();
    let secret = [0x5a; 32];
    let payer = PublicAccountSecret::new(secret);
    let zone: Key = [0x2e; 32];
    let lez_zone = [0x7a; 32];
    let config = Config {
        members: s.iter().map(|x| Member { key: x.key(), roles: role::ALL, weight: 1 }).collect(),
        threshold: 2, timelock_ms: 0, open_execution: true, actions: action_kind::ALL, targets: vec![], limits: vec![],
    };
    let create = vector(&m, Instruction::Create { zone, config }, &payer, 0, &lez_zone);
    let p = Proposal { multisig: m.key(), zone, epoch: 0, nonce: 0, action: Action::Transfer { to: [0x0e; 32], amount: 1200 },
                       expires_ms: 1_800_000_000_000, proposer: s[0].key() };
    let approvals = s.iter().map(|x| x.sign_with_aux(&approve_msg(&proposal_id(&p)), &[0x11; 32])).collect();
    let pay = vector(&m, Instruction::Execute { proposal: p, approvals, executor: None }, &payer, 1, &lez_zone);
    // the payer's keys at further nonces, for the Nim port of the key schedule
    let keys: Vec<String> = [0u128, 1, 2, 255, 256, 1 << 64]
        .iter()
        .map(|n| {
            let (_, pk) = signing_key::<Schnorr>(&payer, Nonce(*n));
            format!("{{\"nonce\": \"{n}\", \"key\": \"{}\", \"keyState\": \"{}\"}}", h(pk.value()), key_state_hex(&payer, *n))
        })
        .collect();
    println!("{{\n  \"source\": \"programs/lez-msig/lez04/host/src/bin/msig_vectors04.rs, LEZ v0.4.1\",");
    println!("  \"program\": \"{}\",\n  \"createKey\": \"{}\",\n  \"multisig\": \"{}\",", h(program.as_ref()), h(&[0x22; 32]), h(m.account().as_ref()));
    println!("  \"payerSecret\": \"{}\",\n  \"zone\": \"{}\",", h(&secret), h(&lez_zone));
    println!("  \"keys\": [\n    {}\n  ],", keys.join(",\n    "));
    println!("  \"create\": {},\n  \"pay\": {}\n}}", create.render("  "), pay.render("  "));
}
