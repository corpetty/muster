{
  description = "muster-ui — QML view + C++ backend calling muster_module through the logos API (P4 loading spike)";

  inputs = {
    # The muster core module — kept as an input ONLY so its published `.lidl`
    # output (packages.<sys>.lidl, a copy of the committed muster.lidl) is read
    # to generate the typed modules().muster_module client. Its own plugin is
    # built by its own flake (the Nim-cdylib builder) and is NOT rebuilt here.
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
    # The host the runner (`.#runner`, `make build`) runs the app in (exo-c67): Basecamp
    # 0.4.0 in standalone mode, the release Muster is built for. The builder's own `nix run`
    # asks Basecamp's `dev` command to build and resolve everything at launch; the runner
    # does that once, at build time, so a self-test starting three instances builds nothing.
    # Not followed: Basecamp keeps its own coherent stack. The 0.4.0 tag.
    logos-basecamp.url = "github:logos-co/logos-basecamp/4ae39f36da61b9b0dda3d0ac3aecaf1eba73f40c";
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

      # `.#runner`: the app in Basecamp 0.4.0's standalone mode (exo-c67), exposed as a
      # buildable PACKAGE so `make build` builds all of it ahead. The same launch as the
      # builder's `nix run` (Basecamp's `dev` command: `--module <the app's install root>
      # --modules-dir <its dependencies, installed>`), resolved here at build time instead
      # of at every launch: the dependency closure is the builder's (collectModuleDeps, what
      # it hands `dev` as --dep-package), installed into one root by Basecamp's own
      # nix/devDeps.nix with its lgpm. muster_ui's backend runs as the core module
      # muster_ui_backend beside muster_module. Arguments (--user-dir) pass through.
      basecamp = inputs.logos-basecamp;
      runnerPkg = system:
        let
          pkgs = import nixpkgs { inherit system; };
          deps = logos-module-builder.lib.common.collectModuleDeps { } system uiInputs
            runnerUi.config.dependencies;
          depsRoot = import "${basecamp}/nix/devDeps.nix" {
            inherit pkgs system;
            lgpm = basecamp.inputs.logos-package-manager.packages.${system}.cli;
          } {
            packages = pkgs.lib.mapAttrsToList (name: package: { inherit name package; }) deps;
            exclude = [ "muster_ui" ];
          };
        in pkgs.writeShellScriptBin "muster-ui" ''
          exec ${basecamp.packages.${system}.app-standalone}/bin/LogosBasecamp \
            --module ${runnerUi.packages.${system}.install} --modules-dir ${depsRoot} "$@"
        '';
    in
      base // {
        packages = builtins.mapAttrs
          (system: sysPkgs: sysPkgs // { runner = runnerPkg system; })
          base.packages;
      };
}
