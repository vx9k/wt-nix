{
  lib,
  buildFHSEnv,
  writeShellScript,
  writeShellScriptBin,
  glib,
  xdg-utils,
  makeDesktopItem,
  symlinkJoin,
  extraPkgs ? (_: [ ]),
}:

let
  # The known launcher hashes are baked into the store path, so a given
  # wt-nix revision always verifies against exactly the list it shipped with.
  bootstrap = writeShellScript "warthunder-bootstrap" ''
    KNOWN_HASHES_FILE=${./launcher-hashes.txt}
    ${builtins.readFile ./bootstrap.sh}
  '';

  # Runs on the host before the sandbox starts; see launcher-entry.sh.
  hideLauncherEntry = writeShellScript "warthunder-hide-launcher-entry" (
    builtins.readFile ./launcher-entry.sh
  );

  # The launcher and game open links (Web Login, news, store) by running
  # /usr/bin/xdg-open. Plain xdg-open would start the browser inside this
  # FHS sandbox, which bubblewrap kills when the launcher exits. Hand URLs
  # to the desktop portal instead, so the browser runs on the host like for
  # Flatpak apps; fall back to xdg-utils when there is no portal.
  xdg-open-portal = writeShellScriptBin "xdg-open" ''
    case "''${1:-}" in
      *://* | mailto:*)
        if [ "$#" -eq 1 ] && ${lib.getExe' glib "gdbus"} call --session \
          --dest org.freedesktop.portal.Desktop \
          --object-path /org/freedesktop/portal/desktop \
          --method org.freedesktop.portal.OpenURI.OpenURI "" "$1" "{}" \
          >/dev/null 2>&1; then
          exit 0
        fi
        ;;
    esac
    exec ${xdg-utils}/bin/xdg-open "$@"
  '';

  fhs = buildFHSEnv {
    pname = "warthunder";
    version = "0.1.0";

    # Libraries needed by the Gaijin launcher (GTK3/sciter UI) and the game
    # client (aces): X11/Wayland, OpenGL/Vulkan, audio, input, networking.
    targetPkgs =
      pkgs:
      (with pkgs; [
        # bootstrap tooling
        bash
        coreutils
        curl
        gnutar
        gzip
        cacert
        zenity
        icoutils # icotool: the menu icon, from the launcher's launcher.ico
        xdg-open-portal # /usr/bin/xdg-open, see above

        # launcher UI
        gtk3
        glib
        pango
        cairo
        gdk-pixbuf
        atk
        harfbuzz
        fontconfig
        freetype
        dejavu_fonts

        # graphics
        libGL
        libglvnd
        vulkan-loader
        libdrm
        libgbm
        wayland
        libxkbcommon
        libxkbfile # dlopen()ed by the game for keyboard layouts

        # audio
        alsa-lib
        libpulseaudio
        pipewire

        # system / misc
        stdenv.cc.cc.lib
        zlib
        openssl
        libgcrypt
        systemd # libudev for gamepads
        dbus
        nss
        nspr
        libcap
        util-linux
        pciutils
        lsb-release

        # X11
        libx11
        libxext
        libxrandr
        libxrender
        libxcursor
        libxi
        libxinerama
        libxfixes
        libxcomposite
        libxdamage
        libxtst
        libxscrnsaver
        libxcb
      ])
      ++ extraPkgs pkgs;

    runScript = bootstrap;

    # Gaijin's launcher rewrites a broken, duplicate menu entry on every start.
    # Hide it on the host, then discard the launcher's writes to it.
    extraPreBwrapCmds = ''
      wt_launcher_entry_args=()
      if wt_launcher_entry="$(${hideLauncherEntry})" && [ -n "$wt_launcher_entry" ]; then
        wt_launcher_entry_args=(--bind /dev/null "$wt_launcher_entry")
      fi
    '';
    extraBwrapArgs = [ ''"''${wt_launcher_entry_args[@]}"'' ];

    meta = {
      description = "War Thunder for NixOS: FHS wrapper around Gaijin's official Linux launcher";
      homepage = "https://warthunder.com";
      # Nix itself only builds a wrapper; the game is unfree and fetched at runtime.
      license = lib.licenses.unfree;
      platforms = [ "x86_64-linux" ];
      mainProgram = "warthunder";
    };
  };

  desktopItem = makeDesktopItem {
    name = "warthunder";
    desktopName = "War Thunder";
    comment = "Free-to-play vehicle combat game (official Gaijin launcher)";
    exec = "warthunder";
    # Installed into the user's icon theme by bootstrap.sh on first start.
    icon = "warthunder";
    # The game window's class, as Gaijin's own entry gives it.
    startupWMClass = "War Thunder (Vulkan, 64bit)";
    categories = [ "Game" ];
    terminal = false;
  };
in
symlinkJoin {
  name = "warthunder";
  paths = [
    fhs
    desktopItem
  ];
  inherit (fhs) meta;
}
