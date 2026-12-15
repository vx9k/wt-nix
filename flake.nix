{
  description = "War Thunder for NixOS — wrapper around Gaijin's official Linux launcher";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = import nixpkgs {
        inherit system;
        # Scoped allowance: only this one package, not all unfree software.
        config.allowUnfreePredicate = pkg: lib.getName pkg == "warthunder";
      };

      # Shared by `nix fmt` and the formatting check, so they never disagree.
      shfmtArgs = "--indent 2 --case-indent --binary-next-line";

      formatter = pkgs.writeShellApplication {
        name = "wt-nix-fmt";
        runtimeInputs = [
          pkgs.nixfmt
          pkgs.shfmt
          pkgs.findutils
        ];
        text = ''
          root="''${1:-.}"
          find "$root" -name '*.nix' -not -path '*/.git/*' -exec nixfmt {} +
          find "$root" -name '*.sh' -not -path '*/.git/*' -exec shfmt ${shfmtArgs} --write {} +
        '';
      };

      lintCheck =
        name: inputs: script:
        pkgs.runCommand "wt-nix-${name}" { nativeBuildInputs = inputs; } ''
          cd ${./.}
          ${script}
          touch $out
        '';
    in
    {
      packages.${system} = {
        warthunder = pkgs.callPackage ./pkgs/warthunder { };
        default = self.packages.${system}.warthunder;
      };

      apps.${system}.default = {
        type = "app";
        program = lib.getExe self.packages.${system}.warthunder;
        meta.description = "Run War Thunder via the official launcher";
      };

      overlays.default = final: _prev: {
        warthunder = final.callPackage ./pkgs/warthunder { };
      };

      nixosModules.default = import ./modules/warthunder.nix self;

      formatter.${system} = formatter;

      checks.${system} = {
        build = self.packages.${system}.warthunder;

        nixfmt = lintCheck "nixfmt" [ pkgs.nixfmt ] ''
          find . -name '*.nix' -exec nixfmt --check {} +
        '';

        shfmt = lintCheck "shfmt" [ pkgs.shfmt ] ''
          find . -name '*.sh' -exec shfmt ${shfmtArgs} --diff {} +
        '';

        shellcheck = lintCheck "shellcheck" [ pkgs.shellcheck ] ''
          find . -name '*.sh' -exec shellcheck --external-sources --shell=bash --severity=style {} +
        '';

        # Evaluates a NixOS system using the module and checks the firewall
        # ports for the launcher's peer-to-peer (TCP + uTP) downloads.
        nixos-module =
          let
            nixos = lib.nixosSystem {
              inherit system;
              modules = [
                self.nixosModules.default
                {
                  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "warthunder";
                  programs.warthunder = {
                    enable = true;
                    openFirewall = true;
                  };
                  boot.loader.grub.enable = false;
                  fileSystems."/" = {
                    device = "nodev";
                    fsType = "tmpfs";
                  };
                  system.stateVersion = "26.05";
                }
              ];
            };
            fw = nixos.config.networking.firewall;
            ok =
              builtins.elem 27032 fw.allowedTCPPorts
              && builtins.elem 27032 fw.allowedUDPPorts
              && builtins.elem 6771 fw.allowedUDPPorts
              && builtins.elem self.packages.${system}.warthunder nixos.config.environment.systemPackages;
          in
          assert lib.assertMsg ok "programs.warthunder did not set the expected packages/firewall ports";
          pkgs.runCommand "wt-nix-nixos-module" { } "touch $out";

        # Offline tests of the download hardening (URL allow-list, archive
        # layout, sha256 verification, refusal leaves the install untouched).
        bootstrap-tests =
          lintCheck "bootstrap-tests"
            [
              pkgs.bash
              pkgs.coreutils
              pkgs.gnutar
              pkgs.gzip
              pkgs.gawk
              pkgs.gnugrep
            ]
            ''
              cp -r --no-preserve=mode . "$TMPDIR/src"
              cd "$TMPDIR/src"
              bash tests/bootstrap-test.sh
            '';

        statix = lintCheck "statix" [ pkgs.statix ] ''
          statix check .
        '';

        deadnix = lintCheck "deadnix" [ pkgs.deadnix ] ''
          deadnix --fail .
        '';

        actionlint =
          lintCheck "actionlint"
            [
              pkgs.actionlint
              pkgs.shellcheck
            ]
            ''
              actionlint -no-color .github/workflows/*.yml
            '';

        # Security audit of the GitHub Actions workflows.
        zizmor = lintCheck "zizmor" [ pkgs.zizmor ] ''
          zizmor --offline --no-progress .github/workflows/
        '';
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          formatter
          pkgs.nixfmt
          pkgs.shfmt
          pkgs.shellcheck
          pkgs.statix
          pkgs.deadnix
          pkgs.actionlint
          pkgs.zizmor
        ];
      };
    };
}
