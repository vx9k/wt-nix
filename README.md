# wt-nix

War Thunder on NixOS, packaged as a Nix flake.

## How it works (and why it's legal)

War Thunder is proprietary, free-to-play software by Gaijin Entertainment.
**This repository contains no Gaijin code or assets, and the Nix store never
holds any.** The flake builds only:

- an FHS environment (`buildFHSEnv`) with the libraries the launcher and game need, and
- a small bootstrap script plus a `.desktop` entry.

On first run, the bootstrap shows a notice and then downloads the **official
Linux launcher** directly from Gaijin's servers
(`yupmaster.gaijinent.com`) into `~/.local/share/WarThunder`. From then on
Gaijin's launcher installs and updates the game itself, the same way it does on
any other distro. You accept Gaijin's EULA / Terms of Service when you install
and play, just as you would anywhere else.

Nothing in this repository changes or works around the game, its anti-cheat
or its updater.

## Usage

### Try it

```sh
nix run github:vx9k/wt-nix
```

The flake allows only this one unfree package, so no global `allowUnfree` is
needed.

### NixOS module

```nix
{
  inputs.wt-nix.url = "github:vx9k/wt-nix";
  # Optional: build against your nixpkgs, so the libraries aren't a second copy.
  inputs.wt-nix.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, wt-nix, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      modules = [
        wt-nix.nixosModules.default
        {
          programs.warthunder.enable = true;
          # programs.warthunder.gamemode = true; # then: gamemoderun warthunder
          # programs.warthunder.openFirewall = true; # more peers for downloads
        }
      ];
    };
  };
}
```

The module installs the package, adds the "War Thunder" menu entry and turns on
`hardware.graphics` (as a default you can override).

#### Faster downloads (TCP and uTP)

The launcher downloads the game peer-to-peer (BitTorrent, including uTP over
UDP) as well as from Gaijin's servers. It listens on TCP and UDP port
**27032** (`localPeerPort` in Gaijin's launcher config) and uses UDP **6771**
to find peers on your LAN. NixOS's firewall drops incoming traffic on those
ports by default. Downloads still work, but with fewer peers, and uTP mostly
only for connections you start. To open them:

```nix
programs.warthunder.openFirewall = true;
# programs.warthunder.peerPort = 27032; # if Gaijin ever changes it
```

Then turn on uTP in the launcher's download settings if you want it. Behind a
home router, also forward TCP+UDP 27032 to your machine for incoming peers.

### Overlay

`wt-nix.overlays.default` adds `pkgs.warthunder`. With the overlay you need to
allow unfree yourself, e.g.:

```nix
nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "warthunder";
```

## Tested

On NixOS unstable (December 2026), AMD GPU with Mesa RADV, PipeWire, Wayland (niri):
launcher 1.0.3.50 runs and downloads the game; game 2.61.0.71 reaches the
login screen on Vulkan with sound, and BattlEye loads.

## Always the latest launcher

Nothing about the launcher is pinned in this flake, so you never wait on a
wt-nix release to get Gaijin's newest version. On **every start**, `warthunder`
sends one quick header-only request to Gaijin's "current launcher" address and
reads the version from the file it points to
(e.g. `wt_launcher_linux_1.0.3.50.tar.gz`). If that differs from the installed
launcher, it downloads the new one before starting. Only the launcher files are
replaced; game data in the install directory is left alone. If you are offline,
or the new download is refused, it starts the launcher you already have.

Files are replaced, never written into, so a launcher that is still running
isn't disturbed, and a copy that stops half-way is redone on the next start.
If you start War Thunder again while it is still downloading the launcher,
the second start waits for the first.

### Dev servers and test clients

The launcher has its own channel selector (Gaijin calls them "circuits"):
`production`, `dev` and `dev-stable`, plus `nightly` and `tournament`, which
only show up when Gaijin enables them for you. Because wt-nix always starts
Gaijin's current launcher, any channel Gaijin opens appears there right away,
with nothing to change on the Nix side. Follow Gaijin's announcements for
when a dev server is open.

## Desktop integration

Checked against launcher 1.0.3.50 and game 2.61.0.71:

- **Browser links** (Web Login, news, store) go through your desktop's portal,
  like Flatpak apps, so they open in your normal browser outside the game's
  sandbox. Without a portal (`xdg.portal.enable`), plain `xdg-open` is used,
  and a browser it starts closes together with the launcher.
- **Menu entry:** wt-nix installs one "War Thunder" entry. On every start,
  Gaijin's launcher writes its own `warthunder-launcher.desktop` into
  `~/.local/share/applications`, and that entry is broken (no working command,
  no icon). wt-nix replaces it with a hidden stub and discards the launcher's
  writes to it, so it doesn't show up as a second, broken entry. If you put your
  own file at that path, wt-nix leaves it alone. The icon is Gaijin's
  `launcher.ico`, which wt-nix copies into `~/.local/share/icons` on first start,
  so the entry shows a generic icon until War Thunder has been started once.
- **Logins and keyrings:** neither the launcher nor the game uses the system
  keyring (no Secret Service, GNOME Keyring or KWallet code), so there is
  nothing to set up. They keep "Save login" in their own files in your home
  directory, which persist between runs. Inside the package the game sees your
  real `machine-id`, hostname and network card, the same on every start, so it
  doesn't look like a new computer. If War Thunder asks you to log in again,
  it comes from Gaijin's side (session expiry, two-factor checks, "Not my
  computer"), not from the packaging.
- **Discord:** the Linux client has no Discord Rich Presence (there is no Discord
  code in it). Discord can still show "Playing" by detecting the running game,
  which works from outside the sandbox.
- **D-Bus** (your session bus) and the desktop portal are available inside the
  package. Nothing in the launcher or game needs more.
- **Tray:** the launcher's minimize-to-tray uses the old XEmbed tray icon, which
  most Wayland desktops don't show. If the launcher seems to vanish while
  downloading, look for the tray options in its settings, or start it again.

## Security

### How downloads are verified

There are two kinds of downloads, verified in different ways.

**Everything Nix builds is verified automatically.** `flake.lock` pins the
exact nixpkgs revision together with a hash of its contents (`narHash`), and
every package Nix fetches is checked against a hash before it is used.
Prebuilt packages from `cache.nixos.org` must also carry a signature from a
key your system trusts. You never compare checksums by hand: a mismatch is a
hard error. This covers the wt-nix wrapper and every library in it.

**Gaijin's launcher is downloaded at runtime, outside Nix,** because it updates
more often than any lock file could keep up with. Gaijin publishes no
checksums or signatures for it, so the bootstrap adds its own layers:

1. **HTTPS only** (TLS 1.2+), including every redirect, and at most 3 redirects.
2. **Allow-list**: the archive must come from a `*.gaijinent.com` host and be
   named `wt_launcher_linux_<version>.tar.gz`, otherwise nothing is downloaded.
3. **Known hashes**: `pkgs/warthunder/launcher-hashes.txt` records the sha256 of
   every launcher release Gaijin has served. The daily CI canary adds new
   versions through a pull request, and fails loudly if a known version's bytes
   ever change. A download that doesn't match is refused.
4. **Trust on first use** for a version newer than your wt-nix revision knows:
   its sha256 is recorded in the install directory, and different bytes for
   that same version are refused later.
5. **Archive inspection** before extracting: only plain files and folders under
   `WarThunder/`. Links, absolute paths and `..` are refused. The archive is
   extracted into a temporary folder and copied over only if every check passed.
   Otherwise the existing install stays untouched.

After that, Gaijin's launcher verifies the game files itself: it checks the
signatures on its `.yup` package files.

`tests/bootstrap-test.sh` checks all of this offline (hostile URLs, symlinks,
`..` paths, wrong hashes, failed copies) as part of `nix flake check`. The
canary's `ci/update-launcher-hashes.sh` uses the same checks as the bootstrap,
so CI and users accept exactly the same downloads.

### What the FHS environment is not

`buildFHSEnv` is a compatibility layer, not a security sandbox: the launcher and
game run as your user with access to your home directory, like on any other
distro. Treat them as you would any proprietary program.

### CI and repository

- Every GitHub Action is pinned to a full commit SHA (Dependabot keeps the pins
  on the latest releases). The Nix installer is pinned by URL and sha256.
- Workflows get no permissions by default; each job asks for the minimum it
  needs. Checkouts don't keep credentials. `zizmor` and `actionlint` audit the
  workflows in `nix flake check`.
- `main` is protected by the rulesets in `.github/rulesets/` (apply with
  `.github/rulesets/apply.sh`): pull requests only, `nix flake check` must pass
  on an up-to-date branch, signed commits, linear history, squash merges, no
  force-pushes or deletion. Repository admins can still merge a pull request
  that fails a rule (for emergencies), but cannot push to `main` directly.
  Tags can't be moved or deleted.
- Secret scanning with push protection, Dependabot security alerts and updates,
  and private vulnerability reporting (see `SECURITY.md`) are enabled.

## Options and commands

| Command / variable | Effect |
| --- | --- |
| `warthunder` | Update the launcher if Gaijin has a newer one, then start it |
| `warthunder -- ARGS…` | Pass `ARGS` straight to Gaijin's launcher |
| `warthunder --update-launcher` | Only check for and install a newer launcher; fails if it can't |
| `warthunder --reinstall-launcher` | Download the current launcher again, then start it |
| `warthunder --version` | Print the installed launcher version; fails if none is installed |
| `warthunder --print-dir` | Print the install directory |
| `WT_DIR=/path` | Install the game somewhere else (e.g. a big games drive) |
| `WT_LAUNCHER_AUTO_UPDATE=0` | Skip the launcher check on start |
| `WT_NONINTERACTIVE=1` | No first-run dialog; print the notice to the terminal (scripts, CI) |

Extra libraries can be added with an override:

```nix
pkgs.warthunder.override { extraPkgs = p: [ p.mangohud ]; }
```

## Uninstall

Remove the package / module, then delete `~/.local/share/WarThunder`
(or your `WT_DIR`).

## Development

```sh
nix develop        # shell with nixfmt, shfmt, shellcheck, statix, deadnix, actionlint, zizmor
nix fmt            # format all Nix and shell files
nix flake check    # build, module + script tests, nixfmt, shfmt, shellcheck, statix, deadnix, actionlint, zizmor
tests/bootstrap-test.sh  # one offline test suite (tests/*-test.sh), without Nix
nix build -o result && ci/launcher-smoke.sh "$PWD/result"  # test against Gaijin's live launcher
```

### CI

GitHub Actions (every action pinned to the commit SHA of its latest release):

- **CI**: `nix flake check` on every push and pull request.
- **Launcher canary**: daily run of `ci/launcher-smoke.sh` against Gaijin's
  live launcher. It fails if the download URL or archive layout changes, or if a
  new launcher needs a library the package doesn't provide. It also records the
  sha256 of each new launcher release in a pull request.
- **Update flake.lock**: weekly pull request bumping nixpkgs.
- **Dependabot**: weekly pull requests that move the pinned actions to new
  releases (SHA and version comment together).

## License

The packaging code in this repository is under the [MIT License](LICENSE).
That covers only wt-nix itself: War Thunder and its launcher are proprietary
software owned by Gaijin Entertainment, which is why the Nix package is marked
`unfree` even though it contains none of their files.

## Disclaimer

wt-nix is an unofficial community project and is not affiliated with or
endorsed by Gaijin Entertainment. "War Thunder" is a trademark of Gaijin
Entertainment.
