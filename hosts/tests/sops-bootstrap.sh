#!/usr/bin/env bash
set -euo pipefail

test_dir=$(mktemp -d "${TMPDIR:-/tmp/opencode}/sops-bootstrap.XXXXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
export HOME="$test_dir/home" XDG_CONFIG_HOME="$test_dir/home/.config"
unset SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD SOPS_AGE_SSH_PRIVATE_KEY_FILE SOPS_AGE_SSH_PRIVATE_KEY_CMD
mkdir -p "$XDG_CONFIG_HOME/sops/age" "$test_dir/secrets/sops"
age-keygen -o "$XDG_CONFIG_HOME/sops/age/keys.txt" 2>/dev/null
operator_recipient=$(age-keygen -y "$XDG_CONFIG_HOME/sops/age/keys.txt")
ssh-keygen -q -t ed25519 -N '' -f "$test_dir/host-key"
host_recipient=$(ssh-to-age -i "$test_dir/host-key.pub")

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# Load only the function under test; bootstrap.sh otherwise starts an installer.
source /dev/stdin < <(sed -n '/^function host_can_decrypt_secrets() (/,/^)/p' "$script_dir/bootstrap.sh")
temp="$test_dir"
nix_secrets_dir="$test_dir/secrets"
target_hostname=test

encrypt_files() {
	for file in test shared; do
		printf 'value: test\n' | sops encrypt --input-type yaml --output-type yaml --age "$1" /dev/stdin >"$nix_secrets_dir/sops/$file.yaml"
	done
}

encrypt_files "$operator_recipient"
if host_can_decrypt_secrets "$test_dir/host-key" 2>/dev/null; then
	echo 'Host check incorrectly accepted the operator identity' >&2
	exit 1
fi
encrypt_files "$host_recipient"
host_can_decrypt_secrets "$test_dir/host-key"
echo 'Host-only SOPS identity check passed'
