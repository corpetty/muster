# Install Muster from its catalogue

**As of 2026-10-08 (exo-dcc.3); updated for Basecamp 0.4.0 on 2026-12-02 (exo-7a3).** For anyone with Logos Basecamp who wants to try Muster. You add Muster's catalogue once, then install Muster like any other app; its dependencies come from the official Logos catalogue. Every label below was read on screen in a fresh Basecamp 0.4.0 profile on 2026-12-02, from a catalogue served locally (`scripts/basecamp-local-catalogue.sh`). The code wins over this page.

> **No Basecamp yet?** Install it from [its releases](https://github.com/logos-co/logos-basecamp/releases) first. Muster's releases up to 0.9.1 also carried an AppImage with Muster inside; there is none since, so this page is the way in.

## What you need

- **Linux (x86_64 or arm64) or an Apple Silicon Mac.** Releases since 0.3.4 carry all three; on a Mac, see also [`macos.md`](macos.md). The private LEZ multisig's provers are built for Linux x86_64 only, so a private multisig needs that platform.
- **Logos Basecamp 0.4.0 or later** (0.4.2 is the current one, in use since 2026-12-17; it builds on 0.4.0's SDK, and the steps below are unchanged as far as testers have reported), from [its releases](https://github.com/logos-co/logos-basecamp/releases). Muster since 0.6.0 runs its backend as a core module, which an older Basecamp cannot start; on Basecamp 0.3.2, stay on Muster 0.5.0 or use its AppImage.
- **About 1 GB of downloads and ten minutes.** Most of it is Muster's dependencies, which come from the official Logos catalogue.

## What adding the catalogue trusts

- **It publishes `muster_module` and `muster_ui`, and `lez_msig_module` and `lez_msig_v04_module`, and nothing else.** The last two ("LEZ Multisig Prover" and "LEZ Multisig Prover (v0.4)") prove a private LEZ multisig's transactions, the first on a LEZ v0.3 zone, the second on a v0.4 one; Muster runs without them and names the one a private multisig on your zone needs. They are built for Linux x86-64 only. Basecamp takes the newest version of a package across every catalogue you enable, so a catalogue that listed an official package's name could replace it. Muster's never does; its release script refuses to.
- **Nothing is signed.** That is true of the official catalogue too. Basecamp checks each download against the hash the catalogue lists, so you get the file the catalogue names. Nothing proves who built it.
- **Muster runs inside your Basecamp with no sandbox**, like every Basecamp module. Adding a catalogue means trusting its publisher with that.
- **Everything else comes from the official Logos catalogue.** Package Manager's install dialog names each package's catalogue: `delivery_module (Logos Official)`, `muster_module (Muster)`.

## 1. Add the catalogue

1. Open **Settings** (the bottom icon in the sidebar) → **Package Repositories**.
2. Under **Add a repository**, paste:

   ```
   https://raw.githubusercontent.com/corpetty/muster/main/catalog/logos-repo.json
   ```

3. Press **Add**. A **Muster** entry appears under **Logos Official**, enabled.

Basecamp accepts only `https://` repository URLs. Any other URL is refused with "unsupported URL scheme (https required in v1)".

## 2. Install Muster

**Install from Applications**, not from Package Manager (see "Known rough edges").

1. Open **Applications**: **Discover Applications** on Basecamp's home page, or the top icon at the bottom of the sidebar.
2. Search `muster`. Muster appears under a **Muster** heading; click it. **Details** lists the packages it needs, with the version of each.
3. Press **Install**. The **Install App?** dialog lists every change, the optional packages (untick what you don't want, below) and two notices; press **Install anyway**, since nothing is signed. When it finishes, the button reads **Open**.

The link `basecamp://app/muster_ui` does the same thing once the catalogue is added. Basecamp asks **Install an app for this?** ("muster_ui can handle this, but it is not installed yet"), and **Install** opens the same dialog.

The dialog lists:

- **Required (13):** Muster and Muster Module from the Muster catalogue. From Logos Official: Delivery Module, LEZ Core Module, keystore_module, eth_rpc_module, EVM Transaction Sender, EVM Fee Estimator, the LEZ RLN and RLN modules Muster names, and the RLN modules Delivery Module 0.4 needs (`rln_module`, `rln_lez_module`, `membership_allocation_client_module`). Each at one version: the one Muster Module accepts.
- **Storage Module, reinstalled.** FileShare uses it, Muster declares it optional, and Basecamp ships it; Basecamp 0.4.0 still plans to replace its own copy with Logos Official's build of the same version, and says "Something here changes who signed it: storage_module is not signed by Logos, who signed the version you have". Storage restarts afterwards.
- **Optional, pre-ticked:** libp2p Networking, Module State (Basecamp ships it), Verified Proxy Module, **Monero Node (local)**, Monero Wallet Backend, the Chat Module, and from the Muster catalogue the two **LEZ Multisig Provers**. The Monero Wallet Backend brings `monero_node_module` and `monero_wallet_core_module` with it.

The dialog offers the newest version each catalogue holds. The packages come from `ui/metadata.json` and `module/metadata.json`; this list was last read on screen for Muster 0.3.0, so the dialog may order or name them a little differently.

### What to untick

**Untick Monero Node (local)**, `monerod_module` by its package name. It is a full Monero node, about 47 MB to download, and Muster does not need it: the Monero wallet can use a remote node. Keep it only if you mean to run your own node.

Keep the rest:
- **Monero Wallet Backend** is how Muster reaches a Monero wallet (Muster declares it optional).
- **Verified Proxy Module** lets Ethereum balances be proven rather than trusted.
- **The LEZ Multisig Provers** prove a private LEZ multisig's transactions, one per LEZ line. Untick them if you won't hold a private multisig: each is about 85 MB, and they install only on Linux x86_64.
- **libp2p Networking** is an optional transport of Delivery, which carries Muster's rooms.

## 3. Open Muster

Press **Open**, or later click Muster's icon in the sidebar. **Needs you** shows **Getting started**: share your contact link, start or join a room, name someone, and (optional) set up an Ethereum account. Your account and chains are set up from there: [`basecamp-fresh-install.md`](basecamp-fresh-install.md), §1 on.

Installing starts nothing. Opening Muster starts the modules it declares.

## Updating

Basecamp shows a new Muster release after **Package Repositories → Refresh** or a restart. Members of a room should run the same version. Muster 0.5.0 cannot read rooms made by 0.4.x or earlier, so after upgrading, start new rooms.

## Known rough edges

- **The install dialog can be taller than the window.** On a screen 900 pixels high its **Install anyway** button is below the edge and the dialog does not scroll; make the window taller (Basecamp 0.4.0).
- **Package Manager times out on Muster.** Package Manager → search `muster` → **INSTALL** downloads Muster and all its dependencies in one request, with a five-minute limit for the whole set (`DOWNLOAD_TIMEOUT_MS` in logos-package-manager-ui). The default download source, **Any**, tries each official package over Logos Storage first, and a stalled attempt waits a minute or two before falling back to GitHub. On 2026-10-08 the result was **Install Failed: Download failed** with nothing installed, twice. **RETRY** started over and failed the same way. Setting Settings → Package Repositories → **Download source: HTTP only** let the third try finish, in 4 min 50 s, just inside the limit. Applications, and the `basecamp://app/muster_ui` link, download one package at a time with five minutes for each, and finished first time.
- **The install dialog's size doesn't change when you untick.** It reads 658.7 MB either way.
- **The link's prompt names the package, not the app**: "muster_ui can handle this".
- **A `basecamp://` link reaches only Basecamp's default profile.** The handler Basecamp registers starts it without `--user-dir`.

## Testing a release locally (maintainers)

`scripts/catalog-release.sh --local <dir> --base-url https://127.0.0.1:<port>` writes a whole catalogue (both files, the icons and the `.lgx` files) for a local server. Because Basecamp requires `https://` for the repository and for every download, the server needs TLS:

1. Make a throwaway CA and a certificate for `127.0.0.1` (`openssl`).
2. Serve `<dir>` over https with that certificate.
3. Start Basecamp with `SSL_CERT_FILE` set to the system bundle plus that CA. Its downloader reads `CURL_CA_BUNDLE`, `SSL_CERT_FILE` or `NIX_SSL_CERT_FILE`, in that order, before the system bundle.

Use a fresh `--user-dir` and `HOME`, so that nothing is installed beforehand. This is how the acceptance run of 2026-10-08 was done (`docs/design/catalogue-install.md`, §7).
