{
  description = "agentbox: headless NixOS microVM sandbox for AI coding agents";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    # agent CLIs move fast, take them from unstable
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      microvm,
      ...
    }@inputs:
    let
      lib = nixpkgs.lib;

      # standalone VM: everything but `system` and `modules` is `agentbox.*` settings
      mkSystem =
        {
          system ? "x86_64-linux",
          modules ? [ ],
          ...
        }@args:
        lib.nixosSystem {
          modules = [
            microvm.nixosModules.microvm
            self.nixosModules.guest
            {
              nixpkgs.hostPlatform = system;
              nixpkgs.config.allowUnfree = true;
              nixpkgs.overlays = [ self.overlays.default ];
              agentbox = removeAttrs args [
                "system"
                "modules"
              ];
            }
          ]
          ++ modules;
        };

      # placeholder settings for checks
      example = {
        name = "agentbox-example";
        sshForward.port = 2222;
        user.name = "alice";
        user.sshKeys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleKeyDoNotUse0000000000000000000000 alice"
        ];
      };
    in
    {
      # for NixOS hosts: microvm.vms.<name>.config.imports = [ agentbox.nixosModules.guest ];
      nixosModules.guest = ./modules/guest.nix;
      nixosModules.default = self.nixosModules.guest;

      overlays.default =
        final: prev:
        let
          unstable = import inputs.nixpkgs-unstable {
            system = prev.stdenv.hostPlatform.system;
            config.allowUnfree = true;
          };
        in
        {
          inherit (unstable) claude-code codex t3code;
        };

      lib = {
        inherit mkSystem;
        # for non-NixOS hosts (plain Debian, a k8s pod, ...): run `bin/microvm-run` from the result
        mkRunner = args: (mkSystem args).config.microvm.declaredRunner;
      };

      templates.default = {
        path = ./templates/default;
        description = "Standalone agentbox with your own settings";
      };

      # eval-only: proves the module evaluates, without building the VM
      checks.x86_64-linux =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          drvOf =
            args: builtins.unsafeDiscardStringContext (mkSystem args).config.microvm.declaredRunner.drvPath;
        in
        {
          eval-defaults = pkgs.writeText "eval-defaults" (drvOf example);
          eval-host-store = pkgs.writeText "eval-host-store" (
            drvOf (
              example
              // {
                hostStore = true;
                sshForward = null;
                t3code.enable = false;
                docker.enable = false;
                git.email = "alice@example.com";
                tailscale.tags = [ "tag:agent" ];
              }
            )
          );
        };

      formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt-tree;
    };
}
