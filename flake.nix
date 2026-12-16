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
      warthunder = self.packages.${system}.warthunder;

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
        default = warthunder;
      };

      apps.${system}.default = {
        type = "app";
        program = lib.getExe warthunder;
        meta.description = "Run War Thunder via the official launcher";
      };

      overlays.default = final: _prev: {
        warthunder = final.callPackage ./pkgs/warthunder { };
      };

      nixosModules.default = import ./modules/warthunder.nix self;

      formatter.${system} = formatter;

      checks.${system} = {
        # The wrapper itself, plus what it installs besides the FHS runner.
        package = pkgs.runCommand "wt-nix-package" { } ''
          test -x ${lib.getExe warthunder}
          grep -qx 'Exec=warthunder' ${warthunder}/share/applications/warthunder.desktop
          touch $out
        '';

        nixfmt = lintCheck "nixfmt" [ pkgs.nixfmt ] ''
          find . -name '*.nix' -exec nixfmt --check {} +
        '';

        shfmt = lintCheck "shfmt" [ pkgs.shfmt ] ''
          find . -name '*.sh' -exec shfmt ${shfmtArgs} --diff {} +
        '';

        shellcheck = lintCheck "shellcheck" [ pkgs.shellcheck ] ''
          find . -name '*.sh' -exec shellcheck --external-sources --shell=bash --severity=style {} +
        '';

        # Evaluates NixOS systems using the module, as the README shows it
        # (no unfree setting), and checks what it installs and which firewall
        # ports it opens for the launcher's peer-to-peer (TCP + uTP) downloads.
        nixos-module =
          let
            nixos =
              settings:
              (lib.nixosSystem {
                inherit system;
                modules = [
                  self.nixosModules.default
                  {
                    programs.warthunder = {
                      enable = true;
                    }
                    // settings;
                    boot.loader.grub.enable = false;
                    fileSystems."/" = {
                      device = "nodev";
                      fsType = "tmpfs";
                    };
                    system.stateVersion = "26.05";
                  }
                ];
              }).config;
            closed = nixos { };
            open = nixos { openFirewall = true; };
            ok =
              builtins.elem warthunder closed.environment.systemPackages
              && closed.hardware.graphics.enable
              && !(builtins.elem 27032 closed.networking.firewall.allowedTCPPorts)
              && builtins.elem 27032 open.networking.firewall.allowedTCPPorts
              && builtins.elem 27032 open.networking.firewall.allowedUDPPorts
              && builtins.elem 6771 open.networking.firewall.allowedUDPPorts;
          in
          assert lib.assertMsg ok
            "programs.warthunder did not set the expected package, graphics or firewall ports";
          pkgs.runCommand "wt-nix-nixos-module" { } "touch $out";

        # Offline tests of the scripts: download hardening (URL allow-list,
        # archive layout, sha256 checks), install and start-up behaviour, menu
        # icon and entry, and the xdg-open portal wrapper.
        tests =
          lintCheck "tests"
            [
              pkgs.bash
              pkgs.coreutils
              pkgs.gnutar
              pkgs.gzip
              pkgs.gawk
              pkgs.gnugrep
              pkgs.util-linux # flock
            ]
            ''
              cp -r --no-preserve=mode . "$TMPDIR/src"
              cd "$TMPDIR/src"
              for suite in tests/*-test.sh; do
                echo "== $suite"
                bash "$suite"
              done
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
