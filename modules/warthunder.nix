self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.warthunder;
in
{
  options.programs.warthunder = {
    enable = lib.mkEnableOption "War Thunder (official Gaijin launcher in an FHS environment)";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.warthunder;
      defaultText = lib.literalExpression "wt-nix.packages.\${system}.warthunder";
      description = "The War Thunder wrapper package to install.";
    };

    gamemode = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable Feral GameMode ({option}`programs.gamemode`). Start War Thunder
        with `gamemoderun warthunder` to use it.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Open the firewall for the launcher's peer-to-peer downloads, so other
        peers can connect to you over TCP and uTP (UDP), and LAN peers can be
        found through Local Service Discovery. Downloads work without this,
        but with fewer peers, and uTP mostly only works for connections you
        start yourself.
      '';
    };

    peerPort = lib.mkOption {
      type = lib.types.port;
      default = 27032;
      description = ''
        The launcher's peer port (`localPeerPort` in Gaijin's launcher
        config), opened for TCP and UDP (uTP, DHT) when
        {option}`programs.warthunder.openFirewall` is set.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
    hardware.graphics.enable = lib.mkDefault true;
    programs.gamemode.enable = lib.mkIf cfg.gamemode true;

    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [ cfg.peerPort ];
      allowedUDPPorts = [
        cfg.peerPort
        # BitTorrent Local Service Discovery (LAN peers).
        6771
      ];
    };
  };
}
