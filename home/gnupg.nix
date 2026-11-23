{
  pkgs,
  isNixOS,
  # Only passed when Home Manager runs as a NixOS module.
  osConfig ? null,
  ...
}:

let
  ini = pkgs.formats.ini { };
in
{
  home.packages = with pkgs; [
    # `pass-wayland` is plain pass with waylandSupport enabled. The override only
    # adds Wayland and leaves x11Support at its default, so `pass -c` copies via
    # wl-copy in the Wayland session and still works for XWayland applications.
    pass-wayland

    # Required by the credential.helper configured in home/git.nix.
    pass-git-helper
  ];

  # Host-to-entry mapping for pass-git-helper. Section names are fnmatch
  # patterns matched against the host git asks about; `target` is the path of
  # the entry inside the password store.
  #
  # Written as an attribute set rather than raw text so adding a host is a line
  # of Nix instead of hand-edited INI. pass-git-helper parses this with Python's
  # configparser, which ignores the whitespace around `=` that the generator
  # produces.
  #
  # Note the consequence of managing it here: the file becomes a symlink into
  # the Nix store and is therefore read-only. New hosts get added in this file
  # and applied with `home-manager switch`, not by editing ~/.config directly.
  # About `username_extractor` / `username`, which both entries below use: without
  # them the helper returns only `password=`, and git has to ask for the username
  # unless it happens to be in the clone URL. The `static` strategy takes the
  # username straight from this mapping, which suits entries that contain nothing
  # but a token.
  #
  # The alternative is keeping the username in the store entry itself: add it as a
  # second line and use the default `specific_line` extractor, or `regex_search`
  # with `regex_username=^login: (.*)$` for a prefixed line. That keeps credential
  # and identity together but needs a manual `pass edit` per entry instead of a
  # line of Nix.
  xdg.configFile."pass-git-helper/git-pass-mapping.ini".source =
    ini.generate "git-pass-mapping.ini" {
      "forgejo.160f93e3-44a9-4676-bb3c-f98a216e1918.pmcp.proact.eu*" = {
        target = "proact/forgejo";
        username_extractor = "static";
        username = "christian";
      };

      "gitlab.proact.eu*" = {
        target = "proact/gitlab.proact.eu";
        username_extractor = "static";
        username = "christian.huth";
      };
    };

  # Installs gnupg -- 2.4.9, which shadows Ubuntu's 2.4.8 because
  # ~/.nix-profile/bin comes first in PATH (see README.md) -- and writes
  # ~/.gnupg/gpg.conf with Home Manager's hardening defaults. There was no
  # gpg.conf here before, so nothing gets overwritten. `mutableKeys` and
  # `mutableTrust` default to true, so the existing keyring and trustdb are
  # left alone.
  programs.gpg.enable = true;

  # Takes the agent over from Ubuntu. Home Manager writes
  # ~/.config/systemd/user/gpg-agent.*, which takes precedence over Ubuntu's
  # units in /usr/lib/systemd/user -- so this is a clean handover, not a
  # conflict. It also silences
  #   gpg: WARNING: server 'gpg-agent' is older than us (2.4.8 < 2.4.9)
  # which appeared while the client came from Nix and the agent from Ubuntu.
  services.gpg-agent = {
    enable = true;

    # Emits exactly
    #   GPG_TTY="$(tty)"
    #   export GPG_TTY
    # into the interactive section of the generated ~/.bashrc. This is why that
    # snippet is no longer set by hand here.
    enableBashIntegration = true;

    # nixpkgs builds gnupg with guiSupport = false on Linux, so no pinentry path
    # is compiled in and the agent would use whatever `pinentry` happens to be
    # in PATH -- currently Ubuntu's. Pin it instead. pinentry-gnome3 fits this
    # GNOME/Wayland session; if a prompt ever fails to appear, adding pkgs.gcr
    # to home.packages is the documented fix and pkgs.pinentry-curses the
    # fallback.
    # Same reasoning as the askpass in home/containerlab.nix: on NixOS follow what
    # the desktop already chose, since plasma6.nix:263 sets pinentry-qt while a
    # GNOME system leaves the nixpkgs default. On Ubuntu there is no system to
    # ask, and that machine runs GNOME.
    pinentry.package =
      if isNixOS then osConfig.programs.gnupg.agent.pinentryPackage else pkgs.pinentry-gnome3;

    # Deliberately not enabled: enableSshSupport would make gpg-agent replace
    # ssh-agent and take over SSH key handling. That is a separate decision from
    # managing GnuPG.

    # No scdaemon. Every GnuPG key here lives in the keyring, none on a card, so
    # it has nothing to do. Running anyway, it drives the YubiKey's CCID
    # interface itself (its built-in CCID driver) and holds on to it: pcscd then
    # logs LIBUSB_ERROR_BUSY, and everything that goes through pcscd loses the
    # YubiKey -- sops via age-plugin-yubikey asks to "insert YubiKey", `ykman
    # piv` finds none. FIDO (SSH keys, WebAuthn) is a separate interface and
    # never affected. Once a key moves onto the YubiKey's OpenPGP applet, replace
    # this with
    #   programs.gpg.scdaemonSettings = { disable-ccid = true; pcsc-shared = true; };
    # so scdaemon goes through pcscd and shares the card with the rest.
    extraConfig = ''
      disable-scdaemon
    '';
  };
}
