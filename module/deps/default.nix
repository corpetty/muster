# Muster's Logos dependencies as BINARIES (docs/design/build-streamline.md, change 1).
#
# muster_module calls every dependency over raw lp_*, and muster_ui calls none. The builders
# read three things from a dependency input, so each is a stub with exactly those:
#   packages.<sys>.lidl          its contract, for the typed wrapper the builder generates for
#                                every dependency (./lidl, or the copies in ../src/api/deps)
#   packages.<sys>.lgx           the package the runner installs (collectModuleDeps →
#                                Basecamp's devDeps.nix → lgpm)
#   config.dependencies, inputs  what that package needs, so the runner's module set closes
#                                over the same modules a source flake's metadata named
# Each .lgx is the release Logos Official (or muster-v0.9.1) published, pinned by
# ./deps.json (url + sha256). No dependency's source flake is fetched or evaluated.
#
# `lgx-portable` is the release cut down to this system's variant: what the runner installs,
# since its host is Basecamp's release (ui/flake.nix, `.#runner`). `lgx` is for a host whose
# liblogos is a DEV build, which loads only a `<platform>-dev` variant: the Nim UI's runner
# (ui#runner-modules-dev, scripts/build-runner-nim.sh). A release carries portable variants
# only, so `lgx` is the release rebuilt by logos-package's own `lgx` tool into a single dev
# variant holding this system's portable payload (the hash tree recomputed, as
# nix-bundle-lgx's dual packages are).
{ nixpkgs, systems, lgxTool }:
let
  lib = nixpkgs.lib;
  pins = removeAttrs (builtins.fromJSON (builtins.readFile ./deps.json)) [ "_comment" ];
  variantOf = {
    x86_64-linux = "linux-amd64";
    aarch64-linux = "linux-arm64";
    aarch64-darwin = "darwin-arm64";
    x86_64-darwin = "darwin-amd64";
  };
  contractOf = name:
    lib.findFirst builtins.pathExists null [
      (./lidl + "/${name}.lidl")
      (../src/api/deps + "/${name}.lidl")
    ];

  stub = name: pin: {
    config.dependencies = pin.dependencies;
    # A dependency's own dependencies resolve through the same stubs.
    inputs = stubs;
    packages = lib.genAttrs systems (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        variant = variantOf.${system};
        lgx = lgxTool system;
        released = pkgs.fetchurl {
          inherit (pin) url hash;
          name = "${name}-${pin.version}-release.lgx";
        };
        # Keep only `keep` (a variant this script adds first, or the system's own).
        cut = keep: ''
          for v in $(tar -xzOf "$f" manifest.json | jq -r '.main | keys[]'); do
            [ "$v" = "${keep}" ] || lgx remove "$f" -v "$v" -y >/dev/null
          done
          lgx verify "$f" >/dev/null
          mkdir -p $out
          mv "$f" $out/
        '';
        prep = ''
          f=${name}-${pin.version}.lgx
          cp ${released} "$f"
          chmod u+w "$f"
          main=$(tar -xzOf "$f" manifest.json | jq -er '.main["${variant}"]') || {
            echo "${name} ${pin.version}: the release has no ${variant} variant" >&2; exit 1; }
        '';
      in
      lib.optionalAttrs (pin ? url) {
        lgx = pkgs.runCommandLocal "${name}-${pin.version}-${variant}-dev-lgx"
          { nativeBuildInputs = [ lgx pkgs.jq pkgs.gnutar pkgs.gzip ]; } (prep + ''
          lgx extract "$f" -v ${variant} -o x >/dev/null
          # extract also copies the package's root assets/ into the variant directory; keep
          # the variant as the release has it (the root assets stay at the root).
          tar -tzf "$f" | grep -q "^variants/${variant}/assets/" || rm -rf x/${variant}/assets
          lgx add "$f" -v ${variant}-dev -f x/${variant}/. -m "$main" -y >/dev/null
        '' + cut "${variant}-dev");
        lgx-portable = pkgs.runCommandLocal "${name}-${pin.version}-${variant}-lgx"
          { nativeBuildInputs = [ lgx pkgs.jq pkgs.gnutar pkgs.gzip ]; } (prep + cut variant);
      }
      // lib.optionalAttrs (contractOf name != null) {
        lidl = pkgs.runCommandLocal "${name}-lidl" { } ''
          mkdir -p $out
          cp ${contractOf name} $out/${name}.lidl
        '';
      });
  };
  stubs = lib.mapAttrs stub pins;
in
stubs
