#!/usr/bin/env bash
# Non-destructive tests: source functions only; never invoke installer main.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/install.sh"

for name in pc laptop thinkpad t14-gen3; do check_name "$name"; done
for name in '' ../escape 'pc";' PC trailing-; do
  if (check_name "$name") 2>/dev/null; then
    die "Accepted invalid or reserved name: $name"
  fi
done
if (check_disk /dev/null) 2>/dev/null; then die 'Accepted a non-disk device'; fi

fixture=$(mktemp -d /tmp/install-test.XXXXXXXX)
# A deterministic stand-in for the hardware scanner, without reading this host.
nixos-generate-config() {
  printf '{ lib, ... }: { nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux"; }\n'
}
write_host "$fixture" test-pc /dev/vda pc
write_host "$fixture" test-laptop /dev/nvme0n1 laptop
grep -q 'self.nixosModules.laptop$' "$fixture/modules/installed/test-laptop.nix"
grep -q 'self.nixosModules.pc$' "$fixture/modules/installed/test-pc.nix"
if grep -q 'self.nixosModules.pc$' "$fixture/modules/installed/test-laptop.nix"; then
  die 'Laptop inherited the PC profile'
fi
if grep -q 'self.nixosModules.laptop$' "$fixture/modules/installed/test-pc.nix"; then
  die 'PC inherited the laptop profile'
fi
grep -q 'device = lib.mkForce "/dev/vda"' "$fixture/modules/installed/test-pc.nix"
grep -q 'hostName = lib.mkForce "test-pc"' "$fixture/modules/installed/test-pc.nix"

# Exercise password persistence without chrooting or touching real accounts.
mkdir -p "$fixture/etc" "$fixture/persist/var/lib/nixos/users"
export password_fixture="$fixture"
passwd() {
  [[ $1 == karl ]] || return 1
  [[ ${password_failure:-0} == 0 ]] || return 1
  # Model shadow-utils atomically replacing /etc/shadow.
  rm -f "$password_fixture/etc/shadow"
  printf 'karl:test-only-password-record\n' > "$password_fixture/etc/shadow"
  chmod 600 "$password_fixture/etc/shadow"
}
export -f passwd
nixos-enter() {
  [[ $1 == --root && $2 == /mnt && $3 == -c ]] || return 1
  local command=$4
  local shadow_path=/etc/shadow persistent_path=/persist/var/lib/nixos/users
  command=${command//"$shadow_path"/"$fixture$shadow_path"}
  command=${command//"$persistent_path"/"$fixture$persistent_path"}
  bash -c "$command"
}
printf 'original\n' > "$fixture/persist/var/lib/nixos/users/shadow"
ln -s "$fixture/persist/var/lib/nixos/users/shadow" "$fixture/etc/shadow"
set_login_password
cmp "$fixture/etc/shadow" "$fixture/persist/var/lib/nixos/users/shadow"
[[ $(stat -c %a "$fixture/persist/var/lib/nixos/users/shadow") == 600 ]]
printf 'unchanged\n' > "$fixture/persist/var/lib/nixos/users/shadow"
export password_failure=1
if set_login_password; then die 'Accepted failed password setup'; fi
[[ $(cat "$fixture/persist/var/lib/nixos/users/shadow") == unchanged ]]
printf 'Installer tests passed; generated fixtures: %s\n' "$fixture"
