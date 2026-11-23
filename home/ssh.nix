# SSH_ASKPASS. Not an aesthetic choice -- without it, every non-interactive ssh
# against the FIDO2 key fails.
#
# ~/.ssh/proact is an `sk-ssh-ed25519@openssh.com` key, i.e. the private half
# lives on the YubiKey (see home/yubikey.nix) and was created with PIN
# verification required. OpenSSH therefore has to prompt for the PIN on *every*
# signature. With a terminal it asks inline; without one it calls $SSH_ASKPASS,
# and if that is unset it falls back to the compiled-in default
# /usr/bin/ssh-askpass.
#
# Nothing provides that path on this machine:
#
#   $ update-alternatives --display ssh-askpass
#   update-alternatives: error: no alternatives for ssh-askpass
#
# so ansible-playbook -- which never gives ssh a TTY -- died with
#
#   ssh_askpass: exec(/usr/bin/ssh-askpass): No such file or directory
#   christian@<ip>: Permission denied (publickey,password).
#
# The second line is the consequence, not a separate problem: the key could not
# be used, so ssh fell through to password auth, which also had no way to ask.
#
# Pointing at seahorse's helper, which is already installed (and is the same one
# home/containerlab.nix uses for sudo -A -- keep the two in sync if it moves).
# Ubuntu's, not Nix's, for the same reason as there: the Nix askpass packages
# measured 773M (lxqt), 182M (ssh-askpass-fullscreen) and 43M (x11_ssh_askpass)
# of closure, which is absurd for a password dialog. The apt alternative would be
# `sudo apt install ssh-askpass-gnome`, which registers /usr/bin/ssh-askpass
# through update-alternatives and would make this variable unnecessary.
#
# SSH_ASKPASS_REQUIRE is deliberately NOT set: left alone, OpenSSH prefers a
# terminal when it has one and only reaches for the helper when it does not,
# which is exactly the wanted behaviour. Setting it to "prefer" would pop a GUI
# dialog even for interactive ssh in a terminal.
#
# ~/.ssh/config IS managed here now: its frame, and the homelab's hosts (see
# `settings` below; all of that is public in the homelab repository anyway). The
# customer host entries are not, and that is deliberate: this repository is
# public, and they are a map of customer infrastructure -- jump hosts, router names per site, and the
# internal ranges 10.46/10.49/10.50/10.55/10.201/172 as wildcard blocks. Fifteen
# blocks, eight IPv4 addresses. Publishing that hands someone a target list, so
# it stays beside the repository rather than in it -- the same reasoning
# home/wireguard.nix applies to the tunnel configurations.
#
# The split: everything customer-specific lives in local files
# ~/.ssh/config.<name> (config.proact, ...), pulled in with `Include`. Home Manager puts that line in the file's *global* section,
# ahead of every match block (programs/ssh.nix:842 vs :844), which matters
# because ssh_config takes the FIRST match for each option -- so the local files
# win over anything declared here, and the blocks below act as fallbacks.
#
# Paths in `Include` without a leading slash are resolved relative to ~/.ssh by
# ssh itself, hence the bare "config.*".
#
# If this repository ever becomes private, the host blocks can move in here as
# `settings.<host>` entries and the Include can go.
#
# NixOS needs none of this askpass handling, which is why the variable below is
# only set off NixOS rather than switched to a Nix path. NixOS derives it already:
#
#   programs.seahorse.enable          -- GNOME sets this (gnome.nix: "programs.
#                                        seahorse.enable = notExcluded pkgs.seahorse")
#     -> programs.ssh.askPassword     = "${pkgs.seahorse}/libexec/seahorse/ssh-askpass"
#     -> environment.variables.SSH_ASKPASS  (programs/ssh.nix)
#
# Setting it here anyway would not be harmless: hm-session-vars.sh is sourced
# from ~/.profile, i.e. AFTER environment.variables, so Home Manager always
# wins. A hardcoded value would silently override whatever the system derived --
# including the correct one, and any later change to programs.ssh.askPassword or
# an `environment.gnome.excludePackages` that drops seahorse. The Plasma laptop
# gets ksshaskpass that way, see home/containerlab.nix for the same pattern.
{ lib, isNixOS, ... }:

{
  home.sessionVariables = lib.mkIf (!isNixOS) {
    SSH_ASKPASS = "/usr/libexec/seahorse/ssh-askpass";
  };

  programs.ssh = {
    enable = true;

    # Off on purpose. Left at its default of true, Home Manager appends a `Host *`
    # block with its own legacy values -- AddKeysToAgent no, Compression no,
    # ControlMaster no, HashKnownHosts no, ServerAliveInterval 0,
    # UserKnownHostsFile ~/.ssh/known_hosts. The hand-written file had no `Host *`
    # at all, so enabling programs.ssh with that default would quietly introduce
    # settings that were never there.
    #
    # It also actively broke the block below: within one `Host` block ssh takes the
    # FIRST occurrence of an option, and the generated file sorts alphabetically,
    # so HM's `AddKeysToAgent no` landed ahead of a lowercase `addKeysToAgent yes`
    # and won. Hence also the ssh_config capitalisation throughout -- keywords are
    # case-insensitive to ssh, but writing them one way makes such a collision
    # visible instead of silent.
    enableDefaultConfig = false;

    # The customer blocks. Not in this repository -- see the top of the file. Every ~/.ssh/config.<name> counts, so a new one needs no change here.
    # Two rules follow from the glob:
    #   - Never keep a backup under that pattern: a config.pre-nix or
    #     config.proact.bak would pull a superseded host list back in. Name it
    #     e.g. config-pre-nix instead.
    #   - Every match must be chmod 600 (at least not group- or world-writable):
    #     ssh checks the permissions of included files too, and one bad file
    #     makes every ssh call fail with "Bad owner or permissions".
    # ssh reads the matches in alphabetical order, first match per option wins.
    # Home Manager emits this ahead of every match block, which is what makes the
    # local files win on overlapping options.
    includes = [ "config.*" ];

    settings = {
      "github.com" = {
        HostName = "github.com";
        User = "christianhuth";
        IdentityFile = "~/.ssh/huthcn.opk.openssh";
        IdentitiesOnly = true;
        AddKeysToAgent = "yes";
      };

      # The homelab, lab.christianhuth.dev (repository christianhuth/homelab).
      "busquets.lab.christianhuth.dev" = {
        User = "huthcn";
      };
      "kroos.lab.christianhuth.dev" = {
        User = "admin";
      };
      "xavi.lab.christianhuth.dev" = {
        User = "admin";
      };

      # The Proxmox nodes, by name and address: root with the homelab key, a
      # resident FIDO2 key on the YubiKey that signs without a touch (homelab
      # repository, platforms/proxmox). accept-new because the nodes get
      # reinstalled: a new node's host key is taken on first contact, a changed
      # one refused -- after a reinstall, `ssh-keygen -R` its names and address.
      # pve.lab.christianhuth.dev (all three nodes behind one name) is left out
      # on purpose: three host keys under one name trip the host key check.
      proxmox-nodes = {
        header = "Host m5-0?.lab.christianhuth.dev pve-0?.lab.christianhuth.dev 192.168.60.11 192.168.60.12 192.168.60.13";
        User = "root";
        IdentityFile = "~/.ssh/homelab";
        IdentitiesOnly = true;
        StrictHostKeyChecking = "accept-new";
      };
    };
  };
}
