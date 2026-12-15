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

      checks.${system} = {
        build = self.packages.${system}.warthunder;
      };
    };
}
