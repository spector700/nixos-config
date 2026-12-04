# Vanaheim NetBird

The `netbird-server` aspect is selected by `vanaheim` and enables both the
server and public proxy. The initial deployment encountered image-tag and
Traefik configuration errors; the fixes still need to be deployed and tested.

## Preparation

Add these values to the host's encrypted SOPS YAML and update the pinned
`nix-secrets` input before selecting the aspect:

- `domain`: the management hostname, without scheme, port, whitespace, or
  trailing dot. The proxy uses subdomains of this hostname.
- `ip`: the VPS public IPv4 (already present in the host's SOPS file).
- `email`: a valid contact email for Let's Encrypt.
- `netbird/auth-secret`: a stable random secret for server authentication.
- `netbird/session-key`: a stable base64-encoded 32-byte session key.
- `netbird/store-key`: a stable base64-encoded 32-byte database encryption key.
- `netbird/proxy-token`: initially a placeholder such as `pending`. Replace it
  with the real token after starting the server, as described below.

Use `openssl rand -base64 32` for each key; remove the trailing `=` padding
from the authentication secret, as in NetBird's setup. Keep the other two
keys padded. Do not put actual values in Nix source, shell history, or logs.
SOPS templates substitute values literally, so use the formats above: do not
use quotes, newlines, backslashes, or other JSON/environment syntax in values.
The server keys are passed through a SOPS-rendered environment file, not the
server JSON. Container environment variables may be visible through Podman
inspection and to processes with sufficient privileges.
The hostname, email, and keys are not automatically validated.

Create DNS records pointing the management hostname and wildcard service
hostnames to the VPS. Open TCP 80 and 443 and
UDP 3478 and 51820 in the Linode firewall; NixOS opens those ports when selected.
Verify SSH remains reachable before any deployment.

## Proxy bootstrap

The proxy cannot register with the placeholder token and may restart or report
errors during bootstrap. After the server is running and healthy, generate a
proxy token once:

```sh
sudo podman exec netbird-server /go/bin/netbird-server \
  --config /etc/netbird/config.yaml admin token create --name default-proxy
```

The token is shown only once. Run this in a private terminal, never a shared
log. Replace the placeholder `netbird/proxy-token` SOPS value with the raw token
and update the secrets input and deploy the resulting configuration. The
proxy's fixed WireGuard port is intended for a single-account
installation. See NetBird's
[proxy setup](https://docs.netbird.io/selfhosted/migration/enable-reverse-proxy)
for token management and recovery; revoke an accidentally exposed token.

This is a two-stage bootstrap, not an automatic initial deployment. Validate the
exact token command and formats against the pinned image at deployment time.
The proxy and server do not configure an exit node.

## Operations and recovery

The database and certificates are under `/persist/netbird`. Back up the
database and the SOPS encryption keys together: changing or losing a key can
make existing data or sessions inaccessible. For a consistent SQLite backup,
stop the services before copying the data, following the upstream
[backup guide](https://docs.netbird.io/selfhosted/maintenance/backup). Store an
encrypted copy off the VPS and test restoration. Back up certificates to
avoid unnecessary ACME requests.

Changing the domain or keys does not migrate an existing installation. There
is no automatic migration guard: plan and verify migration before changing
them. SOPS templates are rendered under `/run/secrets-rendered`; changes to
them restart their respective containers. A public DNS hostname is observable
to clients even when stored in SOPS.

Host networking and loopback trust include local processes; do not grant
untrusted users access to the VPS. After deployment, verify DNS, certificates,
SSH, proxy registration, direct and relayed peer connectivity, and real large
uploads. Review the fixed ports before adding other services.
