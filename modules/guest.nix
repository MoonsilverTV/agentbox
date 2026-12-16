# agentbox guest: headless NixOS sandbox VM for AI coding agents (microvm.nix + qemu), reachable via tailscale.
# Everything host- or user-specific (hostname, user, keys, git identity, ports) is set through `agentbox.*`.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.agentbox;
  inherit (lib) mkOption types;

  # absolute when stateDir is set, else relative to the runner's working dir (microvm.vms sets it)
  imagePath = file: if cfg.stateDir == null then file else "${cfg.stateDir}/${file}";
in
{
  options.agentbox = {
    name = mkOption {
      type = types.str;
      description = "Hostname of the VM, also its name on the tailnet.";
    };

    user = {
      name = mkOption {
        type = types.str;
        description = "Login user. Runs t3code and is the tailscale operator.";
      };
      sshKeys = mkOption {
        type = types.listOf types.str;
        description = "Public SSH keys authorized for the user.";
      };
    };

    git = {
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "System-wide git user.name, unset when null.";
      };
      email = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "System-wide git user.email, unset when null.";
      };
    };

    passwordlessSudo = mkOption {
      type = types.bool;
      default = true;
      description = "Passwordless sudo for wheel. It's a sandbox.";
    };

    vcpu = mkOption {
      type = types.ints.positive;
      default = 4;
    };
    mem = mkOption {
      type = types.ints.positive;
      default = 8192;
      description = "RAM in MiB.";
    };

    mac = mkOption {
      type = types.str;
      default = "02:00:00:00:00:01";
      description = "MAC of the qemu user-mode NIC. Only matters when several agentboxes share a network.";
    };

    sshForward = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            address = mkOption {
              type = types.str;
              default = "127.0.0.1";
              description = "Host address the forward binds to, \"\" for all interfaces.";
            };
            port = mkOption {
              type = types.port;
              description = "Must be unique per VM on a host, the second qemu fails to bind otherwise.";
            };
          };
        }
      );
      example = lib.literalExpression "{ port = 2222; }";
      description = "Host port forwarded to the guest's sshd (bootstrap/fallback access), null to disable. No default on purpose, see `port`.";
    };

    stateDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Directory for the volume images. null keeps them relative to the runner's working dir, which is what microvm.vms on a NixOS host wants.";
    };

    # sizes in MiB, images are sparse
    volumes = {
      nixSize = mkOption {
        type = types.ints.positive;
        default = 50 * 1024;
        description = "Writable nix store overlay.";
      };
      varSize = mkOption {
        type = types.ints.positive;
        default = 20 * 1024;
        description = "/var: tailscale state, ssh host keys, docker.";
      };
      homeSize = mkOption {
        type = types.ints.positive;
        default = 150 * 1024;
      };
    };

    hostStore = mkOption {
      type = types.bool;
      default = false;
      description = "Share the host's /nix/store read-only via virtiofs (needs a virtiofsd, microvm.vms runs one). false bakes the store into an erofs image instead.";
    };

    docker.enable = mkOption {
      type = types.bool;
      default = true;
    };

    tailscale.tags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "tag:agent" ];
      description = "Tags to advertise on login. Tailscale only applies tags at `tailscale up`, so they go into `agentbox-join` (and into the unattended login, if you set services.tailscale.authKeyFile). Your tailnet policy must list the user as a tagOwner.";
    };

    t3code.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Run the t3code backend, exposed on the tailnet via `tailscale serve`.";
    };

    agents = mkOption {
      type = types.listOf types.package;
      default = with pkgs; [
        claude-code
        codex
      ];
      defaultText = lib.literalExpression "with pkgs; [ claude-code codex ]";
      description = "Agent CLIs to install.";
    };

    extraPackages = mkOption {
      type = types.listOf types.package;
      default = [ ];
    };
  };

  config = {
    assertions = [
      {
        assertion = cfg.user.sshKeys != [ ];
        message = "agentbox.user.sshKeys is empty, you would not be able to log in.";
      }
      {
        # nullOr would silently fall back to null, make the choice explicit
        assertion = options.agentbox.sshForward.isDefined;
        message = "agentbox.sshForward is not set: use { port = <unique per VM on this host>; } or null.";
      }
    ];

    microvm = {
      hypervisor = "qemu";
      inherit (cfg) vcpu mem;

      # qemu user-mode NAT, no host bridge/tap needed; tailscale works fine behind NAT
      interfaces = [
        {
          type = "user";
          id = "agentbox"; # qemu netdev id, private to this VM; not the hostname (15 char limit)
          inherit (cfg) mac;
        }
      ];
      forwardPorts = lib.optional (cfg.sshForward != null) {
        from = "host";
        host = { inherit (cfg.sshForward) address port; };
        guest.port = 22;
      };

      # host /nix/store read-only + writable overlay so `nix build`/`nix shell` work inside
      shares = lib.optional cfg.hostStore {
        tag = "ro-store";
        source = "/nix/store";
        mountPoint = "/nix/.ro-store";
        proto = "virtiofs";
      };
      writableStoreOverlay = "/nix/.rw-store";

      volumes = [
        {
          image = imagePath "nix-rw.img";
          mountPoint = config.microvm.writableStoreOverlay;
          size = cfg.volumes.nixSize;
        }
        {
          image = imagePath "var.img";
          mountPoint = "/var";
          size = cfg.volumes.varSize;
        }
        {
          image = imagePath "home.img";
          mountPoint = "/home";
          size = cfg.volumes.homeSize;
        }
      ];
    };

    # mount before activation so state/home dirs land on the volumes, not tmpfs root
    fileSystems."/var".neededForBoot = true;
    fileSystems."/home".neededForBoot = true;

    networking.hostName = cfg.name;

    services.tailscale.enable = true;
    services.tailscale.extraSetFlags = [ "--operator=${cfg.user.name}" ]; # t3 runs `tailscale serve` as the user
    # only used by tailscaled-autoconnect (authKeyFile) and agentbox-join; `tailscale set` cannot apply tags
    services.tailscale.extraUpFlags = [
      "--ssh"
    ]
    ++ lib.optional (
      cfg.tailscale.tags != [ ]
    ) "--advertise-tags=${lib.concatStringsSep "," cfg.tailscale.tags}";
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
      # root fs is tmpfs, keep host keys on /var so they survive restarts
      hostKeys = [
        {
          path = "/var/lib/ssh/ssh_host_ed25519_key";
          type = "ed25519";
        }
      ];
    };

    users.users.${cfg.user.name} = {
      isNormalUser = true;
      extraGroups = [ "wheel" ] ++ lib.optional cfg.docker.enable "docker";
      openssh.authorizedKeys.keys = cfg.user.sshKeys;
    };
    security.sudo.wheelNeedsPassword = !cfg.passwordlessSudo;

    programs.git = lib.mkIf (cfg.git.name != null || cfg.git.email != null) {
      enable = true;
      config.user =
        lib.optionalAttrs (cfg.git.name != null) { inherit (cfg.git) name; }
        // lib.optionalAttrs (cfg.git.email != null) { inherit (cfg.git) email; };
    };

    nix.settings.experimental-features = [
      "nix-command"
      "flakes"
    ];

    virtualisation.docker.enable = cfg.docker.enable;

    systemd.services.t3code = lib.mkIf cfg.t3code.enable {
      wantedBy = [ "multi-user.target" ];
      wants = [
        "tailscaled.service"
        "network-online.target"
      ];
      after = [
        "tailscaled.service"
        "network-online.target"
      ];
      path = [
        "/run/current-system/sw" # agents need git, node, claude, codex, ...
        "/etc/profiles/per-user/${cfg.user.name}"
      ];
      script = ''
        # tailscale serve fails until logged in / connected
        until tailscale ip -4 >/dev/null 2>&1; do sleep 2; done
        exec t3 serve --tailscale-serve
      '';
      serviceConfig = {
        User = cfg.user.name;
        WorkingDirectory = "/home/${cfg.user.name}";
        Restart = "always";
        RestartSec = 5;
      };
    };

    environment.systemPackages =
      (with pkgs; [
        git
        gh
        ripgrep
        fd
        jq
        tmux
        neovim
        nodejs
        bun
        python3
        gcc
        gnumake
      ])
      ++ [
        # first-boot login with the right flags; re-running it later must repeat them, else tailscale refuses
        (pkgs.writeShellScriptBin "agentbox-join" ''
          exec sudo tailscale up ${lib.escapeShellArgs config.services.tailscale.extraUpFlags} "$@"
        '')
      ]
      ++ cfg.agents
      ++ lib.optional cfg.t3code.enable pkgs.t3code
      ++ cfg.extraPackages;

    system.stateVersion = lib.mkDefault "26.05";
  };
}
