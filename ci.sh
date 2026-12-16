#!/usr/bin/env bash
# Local verification, run before pushing. No hosted CI on purpose.
#   ./ci.sh          eval checks, template, formatting
#   ./ci.sh --build  also build the example runner (downloads/builds the full VM closure)
set -euo pipefail
cd "$(dirname "$0")"

step() { printf '\n== %s\n' "$*"; }

step "flake check (eval only)"
nix flake check --no-build

step "checks"
nix build --no-link .#checks.x86_64-linux.eval-defaults .#checks.x86_64-linux.eval-host-store

step "template evaluates against this checkout"
nix eval --raw --no-write-lock-file \
  --override-input agentbox "path:$PWD" \
  "path:$PWD/templates/default#packages.x86_64-linux.default.drvPath" >/dev/null
echo ok

step "formatting"
nix fmt -- --ci

if [[ "${1:-}" == "--build" ]]; then
  step "build example runner"
  nix build --no-link --print-out-paths \
    --expr '(builtins.getFlake (toString ./.)).lib.mkRunner { name = "ci"; user.name = "ci"; user.sshKeys = [ "ssh-ed25519 AAAA ci" ]; sshForward.port = 2222; }' \
    --impure
fi

printf '\nall good\n'
