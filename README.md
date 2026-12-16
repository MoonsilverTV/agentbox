# agentbox

A headless NixOS microVM ([microvm.nix](https://github.com/microvm-nix/microvm.nix) + qemu/KVM) to use as a sandbox for AI coding agents. It joins your tailnet and, optionally, runs the [t3code](https://github.com/pingdotgg/t3code) backend behind `tailscale serve`.

The flake contains no personal data. Hostname, user, SSH keys and git identity are all settings you provide.

## What you get

- qemu user-mode NAT networking, so the host needs no bridge or tap. Tailscale works fine behind NAT.
- A writable nix store overlay, so agents can `nix build` / `nix shell` inside.
- Persistent volumes for the nix overlay, `/var` (tailscale state, SSH host keys, docker) and `/home`. The root fs is tmpfs.
- SSH key-only login, docker, the usual dev tools, `claude-code` and `codex` from nixos-unstable.

## Use it

### On a NixOS host (microvm.nix host module)

```nix
# flake inputs
agentbox.url = "github:MoonsilverTV/agentbox";
agentbox.inputs.nixpkgs.follows = "nixpkgs";
microvm.follows = "agentbox/microvm";

# modules = [ inputs.microvm.nixosModules.host ... ];
microvm.vms.agentbox = {
  autostart = false;
  config = {
    imports = [ inputs.agentbox.nixosModules.guest ];
    agentbox = {
      name = "agentbox";
      user.name = "alice";
      user.sshKeys = [ "ssh-ed25519 AAAA..." ];
      hostStore = true; # share the host's /nix/store via virtiofs
    };
  };
};
```

Pass `pkgs = pkgs;` on `microvm.vms.agentbox` if you want the guest to use the host's package set, overlays included. The guest needs `claude-code`, `codex` and `t3code` in that set, or set `agentbox.agents` / `agentbox.t3code.enable` accordingly. Start and stop it with `systemctl start|stop microvm@agentbox`.

### Anywhere with nix and /dev/kvm (standalone runner)

```sh
nix flake init -t github:MoonsilverTV/agentbox   # edit the REPLACE lines
nix build .#default
./result/bin/microvm-run
```

`lib.mkRunner { ... }` takes the same settings as `agentbox.*`, plus `system` and an optional `modules` list for anything else. The volume images are created on first start, sparse, in `stateDir`.

## Settings (`agentbox.*`)

| Option | Default | |
|---|---|---|
| `name` | required | Hostname and tailnet name |
| `user.name` | required | Login user, t3code user, tailscale operator |
| `user.sshKeys` | required | Must be non-empty. The key comment travels with the key |
| `git.name`, `git.email` | `null` | System git identity, unset when null |
| `passwordlessSudo` | `true` | |
| `vcpu`, `mem` | `4`, `8192` | `mem` in MiB |
| `sshForward` | `{ address = "127.0.0.1"; port = 2222; }` | Host port forwarded to the guest's sshd. `null` disables it, `address = ""` binds all interfaces |
| `stateDir` | `null` | Where the volume images go. `null` means relative to the runner's working dir, which suits `microvm.vms` |
| `volumes.{nix,var,home}Size` | 50G / 20G / 150G | In MiB, sparse |
| `hostStore` | `false` | `true` shares the host store via virtiofs. `false` bakes it into an erofs image |
| `docker.enable` | `true` | |
| `t3code.enable` | `true` | |
| `agents` | `[ claude-code codex ]` | |
| `mac` | `02:00:00:00:00:01` | |
| `extraPackages` | `[ ]` | |

## First boot

```sh
ssh -p 2222 alice@localhost
sudo tailscale up --ssh
```

Tailscale state lives on `var.img`, so this is needed once. After that, `ssh alice@<name>` from anywhere on the tailnet. To wipe the VM, stop it and delete the `*.img` files.

## Development

`./ci.sh` runs the eval checks, the template, formatting and a leak scan. `./ci.sh --build` also builds a full example VM. There is no hosted CI.

The leak scan reads regexes from `.leakcheck`, which is gitignored because the patterns are the private data. Put your names, emails, key fragments and domains in it.
