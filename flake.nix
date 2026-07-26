{
  description = "Selection-first modal editing for Emacs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/e7a3ca8092b61ff85b6a45bf863ea2b2d6a661b3";
    emacs-overlay = {
      url = "github:nix-community/emacs-overlay/723bc7fa2449e2cba507fb3bcd5caaa67728e023";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      emacs-overlay,
    }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ emacs-overlay.overlays.default ];
        };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          emacs = pkgs.emacs-unstable-pgtk;
          kakouneCommandGolfSource = pkgs.fetchFromGitHub {
            owner = "mawww";
            repo = "kakoune";
            rev = "018d402301696834f4ff8443b3cd3df70c13a137";
            hash = "sha256-ha9B0BrckJa4SmR2niEcE869H2LF5XSfvxEiSE3UFqg=";
          };
          kakouneCommandGolf = pkgs.kakoune-unwrapped.overrideAttrs (_old: {
            version = "018d402301696834f4ff8443b3cd3df70c13a137";
            src = kakouneCommandGolfSource;
          });
        in
        {
          default = pkgs.stdenvNoCC.mkDerivation {
            pname = "selection-first";
            version = "0.1.0-pre";
            src = self;
            nativeBuildInputs = [ emacs ];
            buildPhase = ''
              runHook preBuild
              ${pkgs.bash}/bin/bash scripts/byte-compile.sh
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              siteLisp="$out/share/emacs/site-lisp"
              mkdir -p "$siteLisp"
              cp lisp/*.el "$siteLisp/"
              runHook postInstall
            '';
          };
          kakoune-command-golf = kakouneCommandGolf;
          kakoune-command-golf-source = kakouneCommandGolfSource;
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          emacs = pkgs.emacs-unstable-pgtk;
          kakouneCommandGolfSource = pkgs.fetchFromGitHub {
            owner = "mawww";
            repo = "kakoune";
            rev = "018d402301696834f4ff8443b3cd3df70c13a137";
            hash = "sha256-ha9B0BrckJa4SmR2niEcE869H2LF5XSfvxEiSE3UFqg=";
          };
          kakouneCommandGolf = pkgs.kakoune-unwrapped.overrideAttrs (_old: {
            version = "018d402301696834f4ff8443b3cd3df70c13a137";
            src = kakouneCommandGolfSource;
          });
          runGate = name: command: pkgs.runCommandLocal name { nativeBuildInputs = [ emacs ]; } ''
            cd ${self}
            ${pkgs.bash}/bin/bash ${command}
            touch "$out"
          '';
        in
        {
          package = self.packages.${system}.default;
          ert = runGate "selection-first-ert" "scripts/test.sh";
          smoke = runGate "selection-first-smoke" "scripts/smoke.sh";
          benchmark = runGate "selection-first-benchmark" "scripts/benchmark.sh";
          command-golf = pkgs.runCommandLocal "selection-first-command-golf" {
            nativeBuildInputs = [
              emacs
              kakouneCommandGolf
              pkgs.bash
              pkgs.coreutils
              pkgs.jq
            ];
          } ''
            cd ${self}
            export SELECTION_FIRST_GOLF_NIX_ENV=1
            export SELECTION_FIRST_GOLF_PINNED_ENV=1
            ${pkgs.bash}/bin/bash scripts/command-golf.sh --check > "$TMPDIR/report.jsonl"
            ${pkgs.jq}/bin/jq -e 'select(.type == "summary") |
              .required_inventory == 88 and .specified == 46 and
              .provisional_requirements == 42 and .positive_deltas == 0 and
              .metric_gate == "pass" and .parity_claim == "blocked"' \
              "$TMPDIR/report.jsonl" >/dev/null
            ${pkgs.bash}/bin/bash test/kakoune-command-golf-negative.sh
            ${pkgs.bash}/bin/bash test/vimgolf-corpus-test.sh
            touch "$out"
          '';
          installed =
            let
              package = self.packages.${system}.default;
            in
            pkgs.runCommandLocal "selection-first-installed-smoke" { nativeBuildInputs = [ emacs ]; } ''
              emacs --batch --quick \
                -L ${package}/share/emacs/site-lisp \
                --eval "(require 'selection-first)" \
                --eval "(with-temp-buffer (insert \"aa aa\") (selection-first-mode 1) (goto-char 3) (set-mark 1) (activate-mark) (selection-first-gather-same-all) (unless (= 2 (selection-batch-count)) (error \"installed package smoke failed\")))"
              touch "$out"
            '';
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.emacs-unstable-pgtk
              pkgs.git
              pkgs.bash
              pkgs.coreutils
              pkgs.jq
              self.packages.${system}.kakoune-command-golf
            ];
          };
        }
      );
    };
}
