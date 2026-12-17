{
  description = "muster-ui — QML view + C++ backend calling muster_module through the logos API (P4 loading spike)";

  inputs = {
    # The muster core module: its published `.lidl` (packages.<sys>.lidl, a copy of the
    # committed muster.lidl) generates the typed modules().muster_module client, its package
    # is in the runner's module set, its builder is this flake's too (change 2 below), and
    # its `binDeps` output is every other dependency, as a released .lgx (module/deps/).
    # git+file (not path:) so only the git-TRACKED tree is read — a path: input
    # copies untracked build symlinks/scratch, which changes muster_module's
    # derivation and breaks its Nim build (pkg/results). Tracked tree == what
    # `cd module && nix build` uses. Commit module changes for them to be seen.
    # RELATIVE (`../` = the repo root from ui/), so it resolves from any clone —
    # not a machine-local absolute path (exo-1ec.2). A plain `nix build` here uses this
    # pin directly. NOTE (exo-fb7): nix re-fetches a relative git input at eval time
    # ("file:../ not supported") and that fetch + the eval cache can go stale, so
    # `make build` does NOT rely on this ref — it OVERRIDES muster_module with an absolute
    # git+file path derived from $(CURDIR) (portable, computed at build time) and disables
    # the eval cache, making .run/runner a deterministic function of the committed tree.
    muster_module.url = "git+file:../?dir=module";
    # ONE builder for the module and the UI (docs/design/build-streamline.md, change 2). ADR-013
    # asks that the UI build on a basecamp-COHERENT builder, so the generated client + QtRO
    # view-glue compile against basecamp's own cpp-sdk/qt-sdk/protocol and ABI-match its host
    # (exo-c6a). muster_module's builder is that: logos-co/c1572d8f (the builder Basecamp
    # 0.4.0's own apps build with, which builds the backend as the core module
    # muster_ui_backend, `"backend": "module"`, exo-c67) plus two commits that touch only the
    # Nim path, with cpp-sdk, logos-module and plugin-qt pinned to the set Basecamp 0.4.0's own
    # flake.lock names rather than the builder's newer ones. Following it, the UI builds on
    # the host's exact SDK set too, and this lock holds one builder tree instead of two.
    logos-module-builder.follows = "muster_module/logos-module-builder";
    # intents_module's contract (contracts/intents.lidl) for the backend's
    # modules().bind_intents() (exo-c67): Package Manager answers packages.install and
    # packages.show only through intents_module since Basecamp 0.4, so the backend asks
    # there. The file only: nothing of intents_module is built or bundled. Basecamp 0.4.0's rev.
    logos-intents-module.url = "github:logos-co/logos-intents-module/76b1901b9dd6d76991ba58c1bdae78708354a8b8";
    logos-intents-module.inputs.logos-module-builder.follows = "logos-module-builder";
    # The runner's host is Basecamp 0.4.2's RELEASE AppImage, the binary users run, fetched by
    # hash (below, `basecampRelease`) and extracted: nothing of Basecamp is evaluated or built
    # (docs/design/build-streamline.md, "the release as the runner's host"). Its standalone mode
    # (--module, --modules-dir) is in every build. A release loads only portable packages, so
    # the runner installs Muster and its dependencies portable, with the portable lgpm this
    # release's Package Manager links (infra/basecamp/release-0.4.2.env's LGPM_FLAKE).
    logos-package-manager.url = "github:logos-co/logos-package-manager/88fd48e985fb566b2dfd50b1a5b69b3264a7125e";
    # Every Logos dependency the runner bundles (delivery and the RLN modules it needs, lez_core,
    # keystore, signer_manager, eth_rpc, tx_sender, fee, storage) and lez-msig's two provers come
    # in as BINARIES, from muster_module's binDeps: each its released .lgx (module/deps/deps.json)
    # and its vendored contract. No dependency's source flake is an input any more
    # (docs/design/build-streamline.md, change 1). muster_ui calls none of them.
  };

  outputs = inputs@{ logos-module-builder, ... }:
    let
      # metadata.json#dependencies = ["muster_module", …]: muster_module resolves from the input
      # of the same name, so the generated modules().muster_module client is typed and
      # muster_module is in the runner's module set; every other name from muster_module's
      # binDeps, which also close the runner's set over each package's own dependencies.
      uiInputs = inputs.muster_module.binDeps // inputs;
      uiWith = configFile: logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        inherit configFile;
        flakeInputs = uiInputs;
      };

      # Every dependency of muster_ui carries a version range, and the one muster_module asks
      # for the same package; muster_module itself is "~<its version>". Basecamp resolves each
      # dependency of the app it installs, and a bare name resolves to the newest release: a
      # second copy beside the one muster_module accepts, of which Basecamp loads the newest
      # (exo-7a3: lez_core 0.5.1 and 0.8.0, tx_sender 0.1.0 and 0.2.0 in one install plan).
      moduleCfg = builtins.fromJSON (builtins.readFile "${inputs.muster_module}/metadata.json");
      moduleRanges = builtins.listToAttrs (map (d: { inherit (d) name; value = d.version; })
        (moduleCfg.dependencies ++ (moduleCfg.optional_dependencies or [ ])));
      rangeErrors = cfg: builtins.filter (e: e != null) (map (d:
        if builtins.isString d then "${d} names no version range"
        else if d.name == "muster_module" then
          (if d.version == "~${moduleCfg.version}" then null
           else "muster_module is ${d.version}; it must be ~${moduleCfg.version}")
        else if moduleRanges ? ${d.name} && moduleRanges.${d.name} != d.version then
          "${d.name} is ${d.version}; muster_module asks ${moduleRanges.${d.name}}"
        else null) cfg.dependencies);
      checked = file:
        let errs = rangeErrors (builtins.fromJSON (builtins.readFile file));
        in if errs == [ ] then uiWith file
           else throw "ui/${baseNameOf file}: ${builtins.concatStringsSep "; " errs}";

      base = checked ./metadata.json;
      # The runner's muster_ui: the same, with storage_module and both provers among its
      # dependencies, because the builder puts only `dependencies` in the runner's module set
      # (exo-e77). muster_module declares all three optional; the published muster_ui does not
      # require storage_module, since every Basecamp ships its own and requiring it made
      # Basecamp 0.4 swap its signed copy for the catalogue's (exo-991). It is a file beside
      # metadata.json, because the runner reads the icon relative to it; evaluation refuses it
      # unless it is metadata.json plus those three, so the two never drift.
      runnerUi =
        let cfg = builtins.fromJSON (builtins.readFile ./metadata.json);
            runnerCfg = builtins.fromJSON (builtins.readFile ./metadata.runner.json);
            optional = name: { inherit name; version = moduleRanges.${name}; };
            extra = map optional [ "storage_module" "lez_msig_module" "lez_msig_v04_module" ];
        in if runnerCfg == cfg // { dependencies = cfg.dependencies ++ extra; }
           then checked ./metadata.runner.json
           else throw "ui/metadata.runner.json must be ui/metadata.json with storage_module, lez_msig_module and lez_msig_v04_module appended to dependencies";

      nixpkgs = logos-module-builder.inputs.nixpkgs;

      # The Basecamp release the runner hosts the app in: infra/basecamp/release-0.4.2.env's
      # BASECAMP_URL and BASECAMP_SHA256 (SHA256SUMS.txt's). This flake cannot read that file,
      # so scripts/check-run-targets.py (pre-commit, CI) holds the two copies, and the lgpm
      # pin above, equal.
      basecampRelease = {
        version = "0.4.2";
        url = "https://github.com/logos-co/logos-basecamp/releases/download/0.4.2/LogosBasecamp-Desktop-v0.4.2-12e350-x86_64.AppImage";
        sha256 = "22e55a40a3c078b2e6653469416c0779d7fc5cc732140b0db3a9cb6340dabb3b";
      };

      # The app's dependency closure (collectModuleDeps: muster_module from its input, every
      # other module from muster_module's binDeps, each package's own dependencies with it),
      # installed into one root for standalone mode's `--modules-dir`. `portable`: the
      # release's portable variants, with the release's own portable lgpm, as a release
      # Basecamp loads them. Otherwise the `-dev` variants with the dev lgpm, for a host whose
      # liblogos is a dev build: the Nim UI's runner (scripts/build-runner-nim.sh, exo-607).
      modulesRoot = system: portable:
        let
          pkgs = import nixpkgs { inherit system; };
          lgpm = inputs.logos-package-manager.packages.${system}.${if portable then "cli-portable" else "cli"};
          deps = logos-module-builder.lib.common.collectModuleDeps { inherit portable; } system
            uiInputs runnerUi.config.dependencies;
        in pkgs.runCommand "muster-runner-modules${if portable then "" else "-dev"}"
          { nativeBuildInputs = [ lgpm ]; } ''
          mkdir -p $out/modules $out/plugins
          ${pkgs.lib.concatStrings (pkgs.lib.mapAttrsToList (name: package: ''
            for f in ${package}/*.lgx; do
              lgpm --modules-dir $out/modules --ui-plugins-dir $out/plugins --allow-unsigned \
                install --file "$f" >/dev/null
            done
            [ -d $out/modules/${name} ] || [ -d $out/plugins/${name} ] || {
              echo "runner modules: ${name} did not install from ${package}" >&2; exit 1; }
          '') deps)}
        '';

      # `.#runner`: the app in the Basecamp release's standalone mode (exo-c67), exposed as a
      # buildable PACKAGE so `make build` builds all of it ahead: `LogosBasecamp --module <the
      # app's portable install root> --modules-dir <its dependencies, installed portable>`.
      # muster_ui's backend runs as the core module muster_ui_backend beside muster_module.
      # Arguments (--user-dir) pass through. x86_64-linux only: the release AppImage is.
      runnerPkg = system:
        let
          pkgs = import nixpkgs { inherit system; };
          basecamp = pkgs.appimageTools.extractType2 {
            pname = "logos-basecamp";
            inherit (basecampRelease) version;
            src = pkgs.fetchurl { inherit (basecampRelease) url sha256; };
          };
        in pkgs.writeShellScriptBin "muster-ui" ''
          exec ${basecamp}/AppRun \
            --module ${runnerUi.packages.${system}.install-portable} --modules-dir ${modulesRoot system true} "$@"
        '';
    in
      base // {
        packages = builtins.mapAttrs
          (system: sysPkgs: sysPkgs // { runner-modules-dev = modulesRoot system false; }
            // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") { runner = runnerPkg system; })
          base.packages;
      };
}
