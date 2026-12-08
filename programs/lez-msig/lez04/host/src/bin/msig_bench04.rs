//! RFP-005 P.1 / P.2 on LEZ v0.4: the private posture's cost with REAL proving (exo-05f). Refuses
//! RISC0_DEV_MODE. A binary, not a test: LEE refuses its test-utils in a release build, and the
//! tests' dev-dependencies turn them on.
//!
//!   cargo run --release -p msig_host04 --bin msig_bench04 -- [rotate] [M ...]      (default: 1 3 5 10)
//!
//! For each M, on LEE's own state machine:
//! - a public account tops up the group's fee account, its fee out of the credit;
//! - a multisig of max(M, 3) members with threshold M is created at a private PDA;
//! - the public account deposits into its vault;
//! - it pays a public payee with exactly M approvals.
//!
//! With `rotate`, each multisig has max(M + 1, 3) members, so one can leave, and then (D19):
//! - the old fee account's balance moves to the successor's;
//! - M approvals remove a member: the vault retires and its balance moves to the successor;
//! - a late deposit reaches the retired vault, and is swept to the successor.
//!
//! Every step pays its fee inside the proof (D17), as on a zone. Each row: wall time to prove, the
//! transaction's size, and whether the state machine accepted it. The machine comes first, so a
//! figure is never quoted without it.

use std::collections::HashMap;
use std::io::Read;
use std::time::Instant;

use key_protocol::key_management::group_key_holder::GroupKeyHolder;
use lee::{signature::{public_account_id, PublicAccountSecret}, GenesisBuilder, V03State};
use lee_core::{
    account::{Account, AccountId, Actor, ActorState},
    Commitment, MembershipProof,
};
use msig_core::sign::Signer;
use msig_core::*;
use msig_host04::{native_state, program, vault_balance, Msig, PrivateFee, Proven};

const ZONE: Key = [0x2e; 32];
const INBOX: [u8; 32] = [0xfe; 32];
const PAYEE: [u8; 32] = [0x0e; 32];
const FEE: u128 = 100;

fn random32() -> [u8; 32] {
    let mut b = [0u8; 32];
    std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut b)).expect("/dev/urandom");
    b
}

struct Run {
    state: V03State,
    m: Msig,
    note: Option<Account>,
    fee_note: Option<Account>,
    block: u64,
}

impl Run {
    fn proof(&self, id: AccountId, note: &Account) -> MembershipProof {
        self.state.get_proof_for_commitment(&Commitment::new(&id, note)).expect("the note is in the set")
    }
    fn fee(&self) -> PrivateFee {
        let note = self.fee_note.clone().expect("topped up");
        PrivateFee { proof: self.proof(self.m.fee_account().unwrap(), &note), note, amount: FEE, inbox: AccountId::new(INBOX) }
    }
    fn pre(&self) -> Option<(Account, MembershipProof)> {
        self.note.clone().map(|n| (n.clone(), self.proof(self.m.account(), &n)))
    }
    fn states(&self, ids: &[AccountId]) -> HashMap<Actor, ActorState> {
        ids.iter().map(|id| (Actor::native_balance(*id), native_state(&self.state.get_account_by_id(*id)))).collect()
    }
    fn row(&mut self, m: usize, step: &str, keys: &[&PublicAccountSecret], f: impl FnOnce(&Self) -> Result<Proven, lee::error::LeeError>) -> Proven {
        let t = Instant::now();
        let p = f(self).unwrap_or_else(|e| panic!("{step}: {e:?}"));
        let secs = t.elapsed().as_secs_f64();
        let tx = p.signed_by(&self.state.zone(), keys);
        let size = borsh::to_vec(&tx).unwrap().len();
        self.block += 1;
        let ok = self.state.transition_from_privacy_preserving_transaction(&tx, self.block, self.block * 1000).is_ok();
        println!("| {m} | {step} | {secs:.1} | {size} | {} |", if ok { "yes" } else { "NO" });
        assert!(ok, "{step} was not accepted");
        if p.post.is_some() {
            self.note = p.post.clone();
        }
        self.fee_note = Some(p.fee_post.clone().expect("the fee note decrypts"));
        p
    }
}

fn run(m: usize, rotate: bool) {
    let n = if rotate { (m + 1).max(3) } else { m.max(3) };
    let group = GroupKeyHolder::new();
    let ms = Msig::private(AccountId::new([0xa4; 32]), &program().id(), random32(), &group);
    let s: Vec<Signer> = (0..n).map(|_| Signer::random()).collect();
    let depositor = PublicAccountSecret::new(random32());
    let dep = public_account_id(&depositor);
    // test-utils (V03State's own seeding) refuses a release build; the genesis builder does not
    let state = GenesisBuilder::new()
        .with_programs_at([(ms.program, program(), false)])
        .with_public_accounts([(AccountId::new(INBOX), 1), (AccountId::new(PAYEE), 1), (dep, 1_000_000)].map(|(id, b)| (id, Account::funded(b))))
        .build();
    let mut r = Run { state, m: ms, note: None, fee_note: None, block: 0 };
    let (inbox, payee) = (AccountId::new(INBOX), AccountId::new(PAYEE));

    r.row(m, "top-up of the fee account (public → private)", &[&depositor], |r| {
        r.m.top_up_fee_tx(dep, 0, 10_000, None, r.states(&[dep, inbox]))
    });
    let config = Config {
        members: s.iter().map(|x| Member { key: x.key(), roles: role::ALL, weight: 1 }).collect(),
        threshold: m as u32,
        timelock_ms: 0,
        open_execution: true,
        actions: action_kind::ALL,
        targets: vec![],
        limits: vec![],
    };
    r.row(m, &format!("create ({n} members)"), &[], |r| {
        r.m.private_tx(Instruction::Create { zone: ZONE, config }, None, Some(r.fee()), r.states(&[inbox]))
    });
    r.row(m, "deposit (public → the vault)", &[&depositor], |r| {
        let nonce = r.state.get_account_by_id(dep).nonce.0;
        r.m.deposit_tx(dep, nonce, 50_000, r.pre(), Some(r.fee()), r.states(&[dep, inbox]))
    });
    let p = Proposal {
        multisig: r.m.key(),
        zone: ZONE,
        epoch: 0,
        nonce: 0,
        action: Action::Transfer { to: PAYEE, amount: 1_000 },
        expires_ms: 1_000_000,
        proposer: s[0].key(),
    };
    let ins = Instruction::Execute { proposal: p.clone(), approvals: s[..m].iter().map(|x| x.approve(&p)).collect(), executor: None };
    r.row(m, &format!("**execute: pay, {m} signature{}**", if m == 1 { "" } else { "s" }), &[], |r| {
        r.m.private_tx(ins, r.pre(), Some(r.fee()), r.states(&[payee, inbox]))
    });
    assert_eq!(vault_balance(r.note.as_ref().unwrap()), 49_000);
    if rotate {
        rotation(&mut r, m, &s, &depositor);
    }
}

/// D19: the last member leaves, and everything the group holds moves to a successor.
fn rotation(r: &mut Run, m: usize, s: &[Signer], depositor: &PublicAccountSecret) {
    let (inbox, dep) = (AccountId::new(INBOX), public_account_id(depositor));
    let m2 = Msig::private(r.m.program, &program().id(), random32(), &GroupKeyHolder::new());
    r.row(m, "fee sweep (the old fee account → the successor's)", &[], |r| {
        let old = r.fee_note.clone().unwrap();
        let at = (old.clone(), r.proof(r.m.fee_account().unwrap(), &old));
        m2.fee_sweep_tx(&r.m, at, vault_balance(&old), None, FEE, inbox, r.states(&[inbox]))
    });
    // from here the successor's fee account pays, for the retired vault's transactions too
    let paying = r.m.paying_fees_of(&m2);
    let m1 = std::mem::replace(&mut r.m, paying);
    let p = Proposal {
        multisig: m1.key(),
        zone: ZONE,
        epoch: 0,
        nonce: 1,
        action: Action::Rotate { create_key: m2.create_key, successor: m2.key(), changes: vec![ConfigChange::RemoveMember(s[s.len() - 1].key())] },
        expires_ms: 1_000_000,
        proposer: s[0].key(),
    };
    let ins = Instruction::Execute { proposal: p.clone(), approvals: s[..m].iter().map(|x| x.approve(&p)).collect(), executor: None };
    let step = format!("**rotate: {} → {} members, {m} signature{}**", s.len(), s.len() - 1, if m == 1 { "" } else { "s" });
    let done = r.row(m, &step, &[], |r| m1.rotate_tx(&m2, ins, r.pre().unwrap(), Some(r.fee()), r.states(&[inbox])));
    let next = done.note_of(&m2).expect("the successor's first note");
    assert!(matches!(m1.stored_of(r.note.as_ref().unwrap()), Some(Stored::Retired(_))), "the old vault is retired");
    assert_eq!((vault_balance(r.note.as_ref().unwrap()), vault_balance(&next)), (0, 49_000));
    r.row(m, "late deposit (public → the retired vault)", &[depositor], |r| {
        let nonce = r.state.get_account_by_id(dep).nonce.0;
        r.m.deposit_tx(dep, nonce, 700, r.pre(), Some(r.fee()), r.states(&[dep, inbox]))
    });
    let done = r.row(m, "sweep (the retired vault → the successor)", &[], |r| {
        let to = (next.clone(), r.proof(m2.account(), &next));
        m1.sweep_tx(&m2, r.pre().unwrap(), to, Some(r.fee()), r.states(&[inbox]))
    });
    assert_eq!(vault_balance(&done.note_of(&m2).expect("the successor's note")), 49_700);
}

fn main() {
    if std::env::var("RISC0_DEV_MODE").map(|v| v != "0" && !v.is_empty()).unwrap_or(false) {
        eprintln!("refusing: RISC0_DEV_MODE is set; benchmarks are real proofs or nothing (RFP P.1)");
        std::process::exit(2);
    }
    let rotate = std::env::args().skip(1).any(|a| a == "rotate");
    let ms: Vec<usize> = std::env::args().skip(1).filter_map(|a| a.parse().ok()).collect();
    let ms = if ms.is_empty() { vec![1, 3, 5, 10] } else { ms };
    println!("# lez-msig private posture on LEZ v0.4.1 (real proving)");
    println!(
        "host: {} cores; risc0-zkvm 3.1.0; prover: {}",
        std::thread::available_parallelism().map(|n| n.get()).unwrap_or(0),
        std::env::var("RISC0_PROVER").unwrap_or_else(|_| "default (local CPU)".into())
    );
    println!();
    println!("| M | step | prove (s) | tx size (bytes) | accepted |");
    println!("|---|---|---|---|---|");
    let t = Instant::now();
    for m in ms {
        run(m, rotate);
    }
    println!("\nwhole run: {:.0} s", t.elapsed().as_secs_f64());
}
