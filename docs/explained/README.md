# How Muster works, explained

These pages explain Muster's technical design to someone who knows public-key cryptography and
blockchains but has not read the code. Each one says what Muster does and why, which assumptions it
rests on, and where it falls short today.

Every claim names the code that implements it and the test that checks it, so you can check it
yourself. Where something is a known gap, the page says so.

| Page | What it covers |
|---|---|
| [Keys](keys.md) | Every key Muster holds or uses: where each one comes from, where it is kept, who else can use it, and what losing it costs. LEZ keys in detail. |
| [Invariants](invariants.md) | The ten rules the design must never break, each with how the code enforces it and which tests hold it. |

## How to check these claims

- **The tests.** `module/tests/run-suite.sh` runs every unit test and every invariant probe.
  `module/tests/run-suite.sh probes` runs only the probes. These are the tests that check the
  invariants.
- **The typed specifications.** Each invariant has a specification in `contracts/specs/`
  (`derived-exo-*.spec.json`), with acceptance tests that are the probes.
  `scripts/grade-specs.sh` grades every specification against the live code.
- **The claims registry.** `contracts/claims/registry.json` lists every protection Muster
  claims, and every known gap, each with the requirement and test behind it. The in-app
  walkthrough is generated from it.
- **The deeper references.**
  - [`docs/01-furps.md`](../01-furps.md): the requirements.
  - [`docs/02-implementation-plan.md`](../02-implementation-plan.md): the design decisions,
    including the ADRs.
  - [`docs/design/lez-msig-guarantees.md`](../design/lez-msig-guarantees.md): who sees what in
    a LEZ multisig, and which test holds each requirement.
  - [`docs/labbook/`](../labbook/): problems found the hard way, and what was done about them.

## Status

Muster is experimental and **unaudited**. An outside security review of version 0.4.0 led to the
fixes in 0.5.0; no audit has covered later versions. Use it on test networks only.

These pages describe Muster 0.9.1 (2026-12-08) and the `main` branch as of 2026-12-14.

**Last graded 2026-12-14**, against `main` at `c1676d53`: `scripts/grade-specs.sh` passed all
97 checks of the 20 specifications in `contracts/specs/`, the ten invariants' specifications among
them. A grade says the probes found no way to break a rule. It does not prove there is none.
