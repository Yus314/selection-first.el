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
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          emacs = pkgs.emacs-unstable-pgtk;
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
            ];
          };
        }
      );
    };
}
