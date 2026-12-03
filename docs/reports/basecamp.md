# Field report: Logos Basecamp, from Muster

These are findings from running Muster in Logos Basecamp, written for the Basecamp team. Each finding has its evidence and an ask. Muster's own notes on the same work are in `docs/labbook/` and `docs/runbooks/install-from-catalogue.md`.

## 0.4.0 (2026-12-01)

### Installing an app reinstalls the bundled storage_module at the version it already has

Filed as [logos-basecamp#618](https://github.com/logos-co/logos-basecamp/issues/618) (2026-12-03).

**Seen** on 2026-12-02 with Basecamp 0.4.0's release AppImage, a fresh `--user-dir`, and Muster 0.6.0 from Muster's catalogue (`raw.githubusercontent.com/corpetty/muster/main/catalog/logos-repo.json`) beside Logos Official.

**What happens:**
- `muster_module` names `storage_module` as an **optional** dependency, `>=3.0.2 <4.0.0`. Basecamp ships `storage_module` 3.1.0, which satisfies that range.
- Even so, the install dialog plans to replace the bundled copy with Logos Official's build of the same version, 3.1.0.
- It warns: "Something here changes who signed it: storage_module is not signed by Logos, who signed the version you have".
- If the person accepts, Storage restarts.

Any package that depends on storage_module, `storage_ui` included, should trip the same plan.

**Expected:** an installed copy that satisfies the range is kept, as it is for any other installed package. Nothing is downloaded, and no notice about who signed it appears.

**Where it seems to come from (read at `4ae39f36`, not yet confirmed):**
- `app/utils/InstallTrust.cpp` `updatableBundledModules()` lists only `storage_module`, so it is the one bundled module the resolver may plan to replace.
- `PackageCoordinator::resolveDepChangesThen` hands the resolver the installed list (`installedPackagesJson`, `app/ResolverRequest.h`), and the resolver's short-circuit keys on name, version and `rootHash`.
- If the bundled copy's root hash is not the catalogue build's, the short-circuit misses, and the same version is planned as a replacement.

**Ask:** keep an installed module whose version satisfies the requested range, whatever its root hash, unless the person asks for an update. Or, if a re-sign is intended, say so in the notice rather than presenting it as a change of signer.

### The install dialog is taller than a 900 px window

Filed as [logos-basecamp#619](https://github.com/logos-co/logos-basecamp/issues/619) (2026-12-03).

**Seen:** the same session, in a window 900 px tall. The "Install App?" dialog for Muster lists 13 required and 9 optional packages, and does not scroll. The **Install anyway** button for unsigned packages falls below the window's edge, so the install can only be finished by enlarging the window.

**Ask:** scroll the package list, and keep the buttons in view.
