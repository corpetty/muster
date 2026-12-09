# A private LEZ multisig test session

Three people make a private 2-of-3 multisig on the public LEZ testnet, pay from it, and remove one
member, all in Muster. One of them, the **host**, holds the testnet LEZ and creates the multisig.
The other two, the **participants**, need no LEZ at all: approving costs nothing.

This is RFP-005 M1's dogfood journey (exo-0d3.25) without its "add a member" step, which the app
cannot do yet (exo-7bb).

## Before the session: everyone

- **A Linux x86_64 computer with at least 16 GB of memory.** Each private transaction is proved on
  the device of whoever sends it, at up to about 10 GB. Approving a member's removal uses the prover
  too, so everyone needs it, not only the host. macOS and ARM Linux cannot run it yet.
- **Muster 0.9.1.** Download the
  [AppImage](https://github.com/corpetty/muster/releases/download/muster-v0.9.1/Muster-0.9.1-Basecamp-0.4.0-linux-x86_64.AppImage),
  then `chmod +x` it and run it. Click through Basecamp's welcome, then click **M** in the sidebar.
- **The multisig program.** Open **Settings → Advanced**, find **lez-msig program**, paste this and
  press **Save**:

  ```
  5dcbf5e00a19ce528bb84a5cb1448b5a11695379cc2b2b4eb9a789b7d52daff8
  ```

  The LEZ sequencer and zone already default to the testnet (`https://testnet.lez.logos.co`,
  `lez:testnet`): leave them.
- **Keep Muster open for the whole session.** Your copy of Muster joins the multisig and approves
  things on your behalf only while it is running.

## Before the session: the host

Get testnet LEZ into your own Muster. In any room, open **Room details** (the panel icon at the top
right) → **Accounts**, and under **Your LEZ account** press **Copy funding code**. Send the code to
whoever runs the project's funder, and ask for about **0.1 LEZ**. When it lands, **Your LEZ account**
says what it holds.

That covers this session: 0.054 LEZ for the multisig's fees, 0.01 LEZ to put in, and some to spare.
Each private step costs about 0.00575 LEZ from the multisig's own fee account.

## During the session

How long it takes depends on the computers: on a 64-core server each private step proves in 1 to 4
minutes and a removal in about 6. Expect a laptop to be several times slower. Wait for each step to
finish before the next.

### 1. Everyone into one room

1. **Host:** **Start something → Just talk → Open the room — just you**. In the room, press
   **Invite** and copy the **Room code**. Send it to both participants.
2. **Participants:** on **Needs you**, paste it next to **Have a room code?** and press **Join**.
3. **Host:** open **Room details → People**. For each "… asks to join", press **Admit**.

✓ The room's header shows 3 people, and a message any of you sends reaches the other two.

### 2. The host creates the multisig

1. **Host:** **Room details → Accounts → Add an account → LEZ multisig (approvals in the room)**.
   Leave **M** at `2` and the time lock at `0`. Press **Create a private 2-of-3 LEZ multisig**.
2. **Everyone:** do nothing. Each copy of Muster joins by itself.

   ✓ The host's panel shows `private · 2 of 3 · joined 3 of 3 · everyone joined; the opener creates it`.
3. **Host:** in that row, type `0.045` into **LEZ for its fees** and press **Top up the fee account**.
   Your computer proves the top-up, and then creates the multisig by itself.

✓ The row ends in `created, disclosed`, and every member's **Accounts** tab shows the multisig.

### 3. Money in

**Host:** under the multisig, type `0.01` into **amount to put in, in LEZ** and press **Put in from my
account**.

✓ Everyone sees `Vault 0.01 LEZ`.

### 4. A payment, approved by two

1. **Host:** under **Pay from the vault**, enter the recipient and `0.002`, then press **Propose this
   payment**. The proposal counts as your approval.

   The recipient must be a LEZ account that already holds LEZ. Use your own: it is the part of your
   funding code between `muster:lez/` and the next `/`.
2. **Participant A:** on the payment's card in the room, press **Approve**.
3. **Anyone:** when the card says **Ready to settle**, press **Settle on-chain**. That computer proves
   the payment.

✓ The card reads **Settled**, and the vault holds 0.008 LEZ.

### 5. Remove participant B

1. **Host:** under the multisig's members, find participant B and press **Remove (rotates the
   multisig)**. Leave **approvals needed after** empty. It becomes a 2-of-2.
2. **Participant A:** on its card, press **Approve**. The card explains that one transaction retires
   the multisig and moves everything to a new one that B never gets the key to.
3. **Anyone except B:** press **Settle on-chain**. That computer proves two transactions, the fee
   account's move and then the rotation. This is the slowest step.

✓ The old multisig reads `Retired: this multisig rotated…` and the new one holds 0.008 LEZ, 2 of 2.

✓ **Participant B** is out of the room: what the host and A post from now on never reaches B.

### 6. The new multisig works

Repeat step 4 on the new multisig, with the host proposing and A approving, for `0.001`.

✓ It settles, and the vault holds 0.007 LEZ.

## If something goes wrong

Note the step, the time, and what the screen says, then send them with your Muster log, from the
terminal you started it in. Before you retry anything that spends LEZ, look at **Your LEZ account**:
a step that looked stuck may have gone through.

- **A step seems stuck.** Proving takes minutes, and the testnet can go three minutes between blocks.
  Give it 15 minutes. Under the multisig, **Read it from the chain** refreshes what this computer
  knows.
- **"A private multisig needs its prover, which is not installed."** Use the AppImage, which includes
  it.
- **A refusal that names your LEZ account.** It does not hold enough: the top-up needs about
  0.0081 LEZ more than the amount you add.
