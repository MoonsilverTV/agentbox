#!/usr/bin/env bash
# Local verification, run before pushing. No hosted CI on purpose.
#   ./ci.sh          eval checks, template, formatting, leak scan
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

step "leak scan"
# Personal strings that must never land in this repo, one regex per line.
# .leakcheck is gitignored, since the patterns themselves are the private data.
if [[ -f .leakcheck ]]; then
  if git grep -nIiE -f <(grep -v '^\s*\(#\|$\)' .leakcheck) -- . ':!.leakcheck'; then
    echo "leak scan: matches above" >&2
    exit 1
  fi
  echo ok
else
  echo "skipped, no .leakcheck"
fi

if [[ "${1:-}" == "--build" ]]; then
  step "build example runner"
  nix build --no-link --print-out-paths \
    --expr '(builtins.getFlake (toString ./.)).lib.mkRunner { name = "ci"; user.name = "ci"; user.sshKeys = [ "ssh-ed25519 AAAA ci" ]; }' \
    --impure
fi

printf '\nall good\n'
