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

      checks.${system} = {
        build = self.packages.${system}.warthunder;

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
      };
    };
}
