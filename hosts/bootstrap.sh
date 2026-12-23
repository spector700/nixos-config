#!/usr/bin/env bash
set -euo pipefail

# Helpers library
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

# User variables
target_hostname=""
target_destination=""
target_user="spector"
ssh_port_post=5010
ssh_port=22
ssh_key=$HOME/.ssh/id_spector
persist_dir=""
luks_passphrase=""
luks_secondary_drive_labels=""
kexec_extra_flags=""
nix_src_path="/home/${target_user}"
git_root=$(git rev-parse --show-toplevel)
nix_secrets_dir=$HOME/Projects/nix-secrets # Path to the nix-secrets repository

# Create a temp directory for generated host keys
temp=$(mktemp -d)
cleanup_temp=$temp

# Cleanup temporary directory on exit
function cleanup() {
	rm -rf -- "$cleanup_temp"
}
trap cleanup exit

# Copy data to the target machine
function sync() {
	# $1 = user, $2 = source, $3 = destination
	rsync -av --mkpath --filter=':- .gitignore' -e "ssh -oControlMaster=no -l $1 -oport=${ssh_port_post} -i '$ssh_key'" "$2" "$1@${target_destination}:${nix_src_path}"
}

# Usage function
function help_and_exit() {
	echo
	echo "Remotely installs NixOS on a target machine using this nix-config."
	echo
	echo "USAGE: $0 -n <target_hostname> -d <target_destination> -k <ssh_key> [OPTIONS]"
	echo
	echo "ARGS:"
	echo "  -n <target_hostname>                    specify target_hostname of the target host to deploy the nixos config on."
	echo "  -d <target_destination>                 specify ip or domain to the target host."
	echo "  -k <ssh_key>                            specify the full path to the ssh_key you'll use for remote access to the"
	echo "                                          target during install process."
	echo "                                          Example: -k /home/${target_user}/.ssh/my_ssh_key"
	echo
	echo "OPTIONS:"
	echo "  -u <target_user>                        specify target_user with sudo access. nix-config will be cloned to their home."
	echo "                                          Default='${target_user}'."
	echo "  --port <ssh_port_post>                       specify the ssh port to use for remote access. Default=${ssh_port_post}."
	echo '  --luks-secondary-drive-labels <drives>  specify LUKS device names separated by commas.'
	echo '                                          Example: --luks-secondary-drive-labels "cryptprimary,cryptextra"'
	echo '  --kexec-extra-flags <flags>             pass extra flags to kexec.'
	echo "  --impermanence                          Use this flag if the target machine has impermanence enabled. WARNING: Assumes /persist path."
	echo "  --debug                                 Enable debug mode."
	echo "  -h | --help                             Print this help."
	exit 0
}

# Handle command-line arguments
while [[ $# -gt 0 ]]; do
	case "$1" in
	-n)
		shift
		target_hostname=$1
		;;
	-d)
		shift
		target_destination=$1
		;;
	-u)
		shift
		target_user=$1
		nix_src_path="/home/${target_user}"
		;;
	-k)
		shift
		ssh_key=$1
		;;
	--luks-secondary-drive-labels)
		shift
		luks_secondary_drive_labels=$1
		;;
	--kexec-extra-flags)
		shift
		kexec_extra_flags=$1
		;;
	--port)
		shift
		ssh_port_post=$1
		;;
	--temp-override)
		shift
		temp=$1
		;;
	--impermanence)
		persist_dir="/persist"
		;;
	--debug)
		set -x
		;;
	-h | --help) help_and_exit ;;
	*)
		red "ERROR: Invalid option detected."
		help_and_exit
		;;
	esac
	shift
done

if [ -z "$target_hostname" ] || [ -z "$target_destination" ] || [ -z "$ssh_key" ]; then
	red "ERROR: -n, -d, and -k are all required"
	echo
	help_and_exit
fi

if [[ ! "$target_hostname" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
	red "ERROR: Invalid hostname."
	exit 1
fi

# SSH commands
ssh_cmd="ssh \
        -oControlPath=none \
        -oport=${ssh_port_post} \
        -oForwardAgent=yes \
        -oStrictHostKeyChecking=no \
        -oUserKnownHostsFile=/dev/null \
        -i $ssh_key \
        -t $target_user@$target_destination"
# shellcheck disable=SC2001
ssh_root_cmd=$(echo "$ssh_cmd" | sed -e "s|${target_user}@|root@|" -e "s|${ssh_port_post}|${ssh_port}|") # uses @ in the sed switch to avoid it triggering on the $ssh_key value
scp_cmd="scp -oControlPath=none -oport=${ssh_port} -oStrictHostKeyChecking=no -i $ssh_key"

git_root=$(git rev-parse --show-toplevel)
cd "$git_root"

# Setup minimal environment for nixos-anywhere and run it
generated_hardware_config=0
function host_can_decrypt_secrets() (
	set +x
	local host_identity
	host_identity=$(ssh-to-age -private-key -i "$1") || return 1
	for secret in "$nix_secrets_dir/sops/${target_hostname}.yaml" "$nix_secrets_dir/sops/shared.yaml"; do
		env -i PATH="$PATH" HOME="$temp/nonexistent-sops-home" XDG_CONFIG_HOME="$temp/nonexistent-sops-home" \
			SOPS_AGE_KEY="$host_identity" SOPS_AGE_KEY_FILE=/dev/null \
			sops --decrypt "$secret" >/dev/null || return 1
	done
)

function require_user_age_key() (
	set +x
	local secret_file="$nix_secrets_dir/sops/${target_hostname}.yaml" identity recipient expected secret
	if ! identity=$(sops --decrypt --extract '["keys"]["age"]' "$secret_file") ||
		! recipient=$(printf '%s\n' "$identity" | age-keygen -y); then
		red "The host file must already contain a decryptable, valid keys/age before installation."
		return 1
	fi
	expected=$(yq ".keys.users[] | select(anchor == \"${target_user}_${target_hostname}\")" "$SOPS_FILE")
	if [ -z "$expected" ] || [ "$recipient" != "$expected" ]; then
		red "The host user age key does not match its configured recipient."
		return 1
	fi
	for secret in "$secret_file" "$nix_secrets_dir/sops/shared.yaml"; do
		if ! env -i PATH="$PATH" HOME="$temp/nonexistent-sops-home" XDG_CONFIG_HOME="$temp/nonexistent-sops-home" \
			SOPS_AGE_KEY="$identity" SOPS_AGE_KEY_FILE=/dev/null sops --decrypt "$secret" >/dev/null; then
			red "The user age key cannot decrypt $secret. Update its recipients before installation."
			return 1
		fi
	done
)

function secrets_revision_matches_lock() {
	[ "$(python3 -c 'import json; d = json.load(open("flake.lock")); print(d["nodes"][d["nodes"]["root"]["inputs"]["nix-secrets"]]["locked"]["rev"])')" = "$(git -C "$nix_secrets_dir" rev-parse HEAD)" ]
}

function prepare_host_sops() {
	local host_key=$1 host_age_key branch upstream
	local host_secret="sops/${target_hostname}.yaml"
	local -a secret_files=(.sops.yaml "$host_secret" sops/shared.yaml)

	if [ -n "$(git -C "$nix_secrets_dir" status --porcelain)" ]; then
		red "The nix-secrets checkout has uncommitted changes; review them before bootstrapping."
		return 1
	fi
	branch=$(git -C "$nix_secrets_dir" branch --show-current)
	upstream=$(git -C "$nix_secrets_dir" rev-parse --abbrev-ref '@{upstream}') || return 1
	if [ "$branch" != main ] || [ "$(git -C "$nix_secrets_dir" rev-parse HEAD)" != "$(git -C "$nix_secrets_dir" rev-parse "$upstream")" ]; then
		red "nix-secrets must be on main with no local commits ahead of or behind its upstream."
		return 1
	fi
	if [ ! -f "$nix_secrets_dir/$host_secret" ] || [ ! -f "$nix_secrets_dir/sops/shared.yaml" ]; then
		red "Create and configure the host and shared SOPS files before bootstrapping."
		return 1
	fi
	require_user_age_key || return 1
	if [ -z "$(yq ".keys.hosts[] | select(anchor == \"$target_hostname\")" "$SOPS_FILE")" ]; then
		red "No SOPS host recipient exists for $target_hostname; configure its creation rules first."
		return 1
	fi
	if ! no_or_yes "Replace the existing $target_hostname SOPS host recipient and publish the updated secrets?"; then
		if ! secrets_revision_matches_lock; then
			red "The locked nix-secrets revision does not match the local checkout; cannot skip rekeying safely."
			return 1
		fi
		if ! host_can_decrypt_secrets "$host_key"; then
			red "The saved host key cannot decrypt both required secrets files; cannot continue without updating recipients."
			return 1
		fi
		green "The saved host key can decrypt the locked secrets; continuing without replacing recipients."
		return 0
	fi

	host_age_key=$(ssh-to-age <"$host_key.pub")
	sops_update_age_key hosts "$target_hostname" "$host_age_key"
	for secret in "$host_secret" sops/shared.yaml; do
		sops --config "$SOPS_FILE" updatekeys -y "$nix_secrets_dir/$secret"
	done

	# Prove the generated host identity can decrypt both files without printing secrets.
	if ! host_can_decrypt_secrets "$host_key"; then
		red "The saved host key cannot decrypt both required secrets files; refusing to publish."
		return 1
	fi

	git -C "$nix_secrets_dir" add -- "${secret_files[@]}"
	if ! git -C "$nix_secrets_dir" diff --cached --quiet; then
		git -C "$nix_secrets_dir" commit -m "chore: update ${target_hostname} host recipient"
	fi
	git -C "$nix_secrets_dir" push
	nix flake update nix-secrets
	if ! secrets_revision_matches_lock; then
		red "The locked nix-secrets revision does not match the published checkout."
		return 1
	fi
}

function nixos_anywhere() {
	green "Installing NixOS on remote host $target_hostname at $target_destination"
	local impermanence_enabled
	impermanence_enabled=$(nix eval --json --no-write-lock-file ".#nixosConfigurations.${target_hostname}.config.modules.boot.impermanence.enable") || return 1
	if { [ "$impermanence_enabled" = true ] && [ -z "$persist_dir" ]; } ||
		{ [ "$impermanence_enabled" = false ] && [ -n "$persist_dir" ]; }; then
		red "The --impermanence flag does not match the target host configuration."
		return 1
	fi

	###
	# nixos-anywhere extra-files generation
	###
	local key_dir="${XDG_STATE_HOME:-$HOME/.local/state}/nixos-bootstrap/$target_hostname"
	local host_key="$key_dir/ssh_host_ed25519_key"
	install -d -m700 "$key_dir"
	if [ ! -f "$host_key" ]; then
		ssh-keygen -t ed25519 -f "$host_key" -C "$target_user"@"$target_hostname" -N ""
	fi
	if [ ! -f "$host_key.pub" ]; then
		red "Missing public key for $host_key; review the saved key before retrying."
		return 1
	fi
	if [ "$(ssh-keygen -y -f "$host_key" | awk '{print $1, $2}')" != "$(awk '{print $1, $2}' "$host_key.pub")" ]; then
		red "The saved SSH host key and public key do not match."
		return 1
	fi
	chmod 600 "$host_key"
	prepare_host_sops "$host_key"

	green "Preparing the saved SSH host key for $target_hostname."
	# Create the directory where sshd expects to find the host keys
	install -d -m755 "$temp/$persist_dir/etc/ssh"

	# Generate host ssh key pair without a passphrase
	install -m600 "$host_key" "$temp/$persist_dir/etc/ssh/ssh_host_ed25519_key"
	install -m644 "$host_key.pub" "$temp/$persist_dir/etc/ssh/ssh_host_ed25519_key.pub"

	# Set the correct permissions so sshd will accept the key
	chmod 600 "$temp/$persist_dir/etc/ssh/ssh_host_ed25519_key"

	green "Adding ssh host fingerprint at $target_destination to ~/.ssh/known_hosts"
	# This will fail if we already know the host, but that's fine
	ssh-keyscan -p "$ssh_port" "$target_destination" | grep -v '^#' >>~/.ssh/known_hosts || true

	###
	# nixos-anywhere installation
	###
	if [ -n "$luks_secondary_drive_labels" ] || no_or_yes "Does this host require a LUKS passphrase at /tmp/disko-password?"; then
		blue "Enter the LUKS encryption passphrase:"
		case $- in *x*)
			debug_was_enabled=1
			set +x
			;;
		*) debug_was_enabled=0 ;; esac
		IFS= read -rs luks_passphrase
		printf '\n'
		if [ -z "$luks_passphrase" ]; then
			red "The LUKS passphrase must not be empty."
			exit 1
		fi
		printf '%s' "$luks_passphrase" | ssh -T -oControlPath=none -p "$ssh_port" -oStrictHostKeyChecking=no -i "$ssh_key" "root@$target_destination" 'umask 077; cat > /tmp/disko-password'
		if [ "$debug_was_enabled" = 1 ]; then set -x; fi
	fi
	if [ -n "${luks_secondary_drive_labels}" ]; then
		luks_setup_secondary_drive_decryption
	fi

	# If you are rebuilding a machine without any hardware changes, this is likely unneeded or even possibly disruptive
	if no_or_yes "Generate a new hardware config for this host? This overwrites the existing hardware config."; then
		hardware_config="${git_root}/hosts/${target_hostname}/_hardware-configuration.nix"
		if [ -L "$hardware_config" ]; then
			red "Refusing to overwrite symlink $hardware_config. Review it manually first."
			return 1
		fi
		green "Generating _hardware-configuration.nix on $target_hostname. Ensure the host aspect imports it."
		SHELL=/bin/sh nix run github:nix-community/nixos-anywhere -- \
			--ssh-port "$ssh_port" \
			--post-kexec-ssh-port "$ssh_port" \
			--extra-files "$temp" \
			--kexec-extra-flags "$kexec_extra_flags" \
			--flake .#"$target_hostname" \
			root@"$target_destination" \
			-i "$ssh_key" \
			--generate-hardware-config nixos-generate-config "$hardware_config"

		generated_hardware_config=1
	else
		green "Skipping hardware-configuration.nix generation."
		SHELL=/bin/sh nix run github:nix-community/nixos-anywhere -- \
			--ssh-port "$ssh_port" \
			--post-kexec-ssh-port "$ssh_port" \
			--extra-files "$temp" \
			--kexec-extra-flags "$kexec_extra_flags" \
			--flake .#"$target_hostname" \
			root@"$target_destination" \
			-i "$ssh_key"
	fi

	if ! yes_or_no "Has your system restarted and are you ready to continue? (no exits)"; then
		exit 0
	fi

	green "Adding $target_destination's ssh host fingerprint to ~/.ssh/known_hosts"
	ssh-keyscan -p "$ssh_port_post" "$target_destination" | grep -v '^#' >>~/.ssh/known_hosts || true

	if [ -n "$persist_dir" ]; then
		$ssh_cmd "if ! [ /etc/machine-id -ef $persist_dir/etc/machine-id ]; then sudo cp /etc/machine-id $persist_dir/etc/machine-id; fi"
		$ssh_cmd "sudo cp -R /etc/ssh/ $persist_dir/etc/ssh/ || true"
	fi
}

function sops_generate_host_age_key() {
	green "Generating an age key based on the new ssh_host_ed25519_key"

	# Get the SSH key
	target_key=$(ssh-keyscan -p "$ssh_port_post" -t ssh-ed25519 "$target_destination" 2>&1 | grep ssh-ed25519 | cut -f2- -d" ") || {
		red "Failed to get ssh key. Host down or maybe SSH port now changed?"
		exit 1
	}

	host_age_key=$(echo "$target_key" | ssh-to-age)

	if grep -qv '^age1' <<<"$host_age_key"; then
		red "The result from generated age key does not match the expected format."
		yellow "Result: $host_age_key"
		yellow "Expected format: age10000000000000000000000000000000000000000000000000000000000"
		exit 1
	fi

	green "Updating nix-secrets/.sops.yaml"
	sops_update_age_key "hosts" "$target_hostname" "$host_age_key"
}

function luks_setup_secondary_drive_decryption() {
	green "Generating /luks-secondary-unlock.key"
	local key=${persist_dir}/luks-secondary-unlock.key
	$ssh_root_cmd "dd bs=512 count=4 if=/dev/random of=$key iflag=fullblock && chmod 400 $key"

	green "Cryptsetup luksAddKey will now be used to add /luks-secondary-unlock.key for the specified secondary drive names."
	IFS=, read -r -a drivenames <<<"$luks_secondary_drive_labels"
	for name in "${drivenames[@]}"; do
		if [[ ! "$name" =~ ^[a-zA-Z0-9_.+-]+$ ]]; then
			red "Invalid LUKS device name: $name"
			return 1
		fi
		device_path=$(ssh -T -oControlPath=none -p "$ssh_port" -oStrictHostKeyChecking=no -i "$ssh_key" "root@$target_destination" "cryptsetup status '$name' | awk '/device:/ {print \$2}'")
		if [[ ! "$device_path" =~ ^/dev/[a-zA-Z0-9_./+-]+$ ]]; then
			red "Invalid device path returned for $name"
			return 1
		fi
		case $- in *x*)
			debug_was_enabled=1
			set +x
			;;
		*) debug_was_enabled=0 ;; esac
		printf '%s' "$luks_passphrase" | ssh -T -oControlPath=none -p "$ssh_port" -oStrictHostKeyChecking=no -i "$ssh_key" "root@$target_destination" "cryptsetup luksAddKey --key-file - '$device_path' '$key'"
		if [ "$debug_was_enabled" = 1 ]; then set -x; fi
	done
}

# Validate required options
# FIXME(bootstrap): The ssh key and destination aren't required if only rekeying, so could be moved into specific sections?
if [ -z "${target_hostname}" ] || [ -z "${target_destination}" ] || [ -z "${ssh_key}" ]; then
	red "ERROR: -n, -d, and -k are all required"
	echo
	help_and_exit
fi

installed=0
if no_or_yes "Run nixos-anywhere installation? This can erase the target disks."; then
	nixos_anywhere
	installed=1
fi

updated_age_keys=0
if [ "$installed" = 0 ] && yes_or_no "Generate host (ssh-based) age key?"; then
	sops_generate_host_age_key
	updated_age_keys=1
fi

if yes_or_no "Generate user age key?"; then
	# This may end up creating the host.yaml file, so add creation rules in advance
	sops_setup_user_age_key "$target_user" "$target_hostname"
	# We need to add the new file before we rekey later
	cd "$nix_secrets_dir"
	git add sops/"${target_hostname}".yaml
	cd - >/dev/null
	updated_age_keys=1
fi

if [[ $updated_age_keys == 1 ]]; then
	# If the age generation commands added previously unseen keys (and associated anchors) we want to add those
	# to some creation rules, namely <host>.yaml and shared.yaml
	sops_add_creation_rules "${target_user}" "${target_hostname}"
	# Since we may update the sops.yaml file twice above, only rekey once at the end
	just rekey
	green "Updating flake input to pick up new .sops.yaml"
	nix flake update nix-secrets
fi

if yes_or_no "Do you want to copy your full nix-config and nix-secrets to $target_hostname?"; then
	green "Adding ssh host fingerprint at $target_destination to ~/.ssh/known_hosts"
	ssh-keyscan -p "$ssh_port_post" "$target_destination" 2>/dev/null | grep -v '^#' >>~/.ssh/known_hosts || true
	green "Copying full nix-config to $target_hostname"
	sync "$target_user" "${git_root}"
	green "Copying full nix-secrets to $target_hostname"
	sync "$target_user" "${nix_secrets_dir}"

	# FIXME(bootstrap): Add some sort of key access from the target to download the config (if it's a cloud system)
	if yes_or_no "Do you want to rebuild immediately?"; then
		green "Rebuilding nix-config on $target_hostname"
		$ssh_cmd "cd ${nix_src_path}/$(basename "$git_root") && sudo nixos-rebuild --impure --show-trace --flake .#$target_hostname switch"
	fi
else
	echo
	green "Installation was skipped or completed."
	echo "Post-install config build instructions:"
	echo "To copy nix-config from this machine to the $target_hostname, run the following command"
	echo "just sync $target_user $target_destination $nix_src_path"
	echo "To rebuild, sign into $target_hostname and run the following command"
	echo "cd ${nix_src_path}/$(basename "$git_root")"
	echo "sudo nixos-rebuild --show-trace --flake .#$target_hostname switch"
	echo
fi

if [[ $generated_hardware_config == 1 ]]; then
	if no_or_yes "Do you want to commit and push the generated _hardware-configuration.nix for $target_hostname to nix-config?"; then
		(pre-commit run --all-files 2>/dev/null || true) &&
			git add "$git_root/hosts/$target_hostname/_hardware-configuration.nix" &&
			(git commit -m "feat: hardware-configuration.nix for $target_hostname" || true) &&
			git push
	fi
fi

green "Success!"
