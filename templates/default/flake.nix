{
  description = "My agentbox";

  inputs.agentbox.url = "github:MoonsilverTV/agentbox";

  outputs =
    { agentbox, ... }:
    {
      # nix build .#default && ./result/bin/microvm-run
      packages.x86_64-linux.default = agentbox.lib.mkRunner {
        name = "agentbox"; # REPLACE: hostname / tailnet name
        user.name = "alice"; # REPLACE
        user.sshKeys = [ "ssh-ed25519 AAAA...REPLACE" ];
        # git.name = "Alice";
        # git.email = "alice@example.com";

        vcpu = 4;
        mem = 8192; # MiB
        stateDir = "/var/lib/agentbox"; # volume images, must be writable by whoever runs the VM
        # sshForward = { address = "127.0.0.1"; port = 2222; }; # default, null disables

        # modules = [ ({ pkgs, ... }: { agentbox.extraPackages = [ pkgs.go ]; }) ];
      };
    };
}
