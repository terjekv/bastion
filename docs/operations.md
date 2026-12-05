# Operating Bastion

## Named enrollment

Bastion login requires an administrator to enroll the person in `access/users/USERNAME/`. Use a lowercase letter first, then lowercase letters, digits, underscores or hyphens, up to 32 characters total. The name `bastion` and system account names are reserved. Limit write access to bastion administrators. Make `access/`, `users/` and each account directory traversable and readable by the container (mode 0755).

- **Raw keys.** Install the person's public hybrid keys in their own `authorized_keys` file, one per line (mode 0644). Each person keeps their private keys on their workstation.
- **Certificates.** Put the trusted hybrid CA's public key in `access/user_ca.pub` (mode 0644). Create the person's account directory and issue them a hybrid user certificate with their bastion username as its principal. A certificate-only account can have an empty directory.
- **Apply changes.** The bastion loads all account directories at startup and requires at least one user to start. For a new user on a running instance, follow the steps below. To rotate an existing user's keys or change CA trust, update the files and run `docker compose restart bastion`. To remove access, move the person's directory outside `access/users/`, remove any [phone enrollment](two-factor.md#recovery-and-removal) and restart the service. Restarting disconnects existing clients.

**Upgrading from v2.0.1.** Identify the owner of each old key and enroll it in their account. Have each holder of a shared private key generate a personal key. For CA users, install the public CA as `access/user_ca.pub` and reissue certificates with personal principals. Change each workstation's bastion `User` setting to the enrolled name. Retire the old top-level `authorized_keys` and `trusted_user_ca_keys` from the mount. Recreate the service with the new image and Compose file under the same project name to keep its host-key volume. Verify a named jump and the bastion fingerprint from a trusted console before closing your management session.

### Add a user to a running bastion

From the Compose project on the Docker host, install Carol's public hybrid key and activate her account.

```sh
mkdir -p access/users/carol
chmod 0755 access/users/carol
install -m 0644 carol.pub access/users/carol/authorized_keys
docker compose exec -T bastion bastion-add-user carol
```

For a certificate issued by the bastion's currently trusted CA, create the directory and run the same command. The certificate must include `carol` as a principal. If TOTP is enabled, also run `docker compose exec bastion bastion-enroll carol` at a trusted terminal to enroll her phone.

Carol can now open a new connection. Existing SSH connections stay open. Repeating the command for an active user keeps their UID and keys. Keep Carol's directory on the host so the bastion loads her account after recreation.

Runtime activation requires v3.1.0 or later. On v3.0.0, restart the bastion after adding the enrollment directory.

## Access and forwarding

The deployment uses the root [Compose file](../docker-compose.yml) and [.env.example](../.env.example). `BASTION_IMAGE` selects the image. `BIND_ADDRESS` and `BIND_PORT` select the published host socket. `PERMIT_OPEN` and `PERMIT_LISTEN` control the bastion's forwarding policy. After editing `.env`, run `docker compose up -d` to recreate the service with the new settings.

| Control | Operational boundary |
| --- | --- |
| Bastion authentication | The default requires the named user's hybrid key or certificate. The optional [2FA deployment](two-factor.md) additionally requires their personal TOTP code. Each destination enforces its own accounts and permissions. |
| Experimental hybrid keys | `BASTION_EXPERIMENTAL_KEYS=yes` adds the OpenSSH 10.4/10.5 raw key format for host and user authentication. Enroll each user's public key and pin the separate experimental host key. The default is `no`. [Client and server setup](compatibility.md#use-an-experimental-mac-key) |
| Revocation and expiry | Removing a CA removes that trust path for **all** its certificates. The image has no configured OpenSSH Key Revocation List (KRL) for revoking an individual certificate. Expiry prevents a new authentication, but an established connection can continue forwarding. Check for other authorization paths, including a directly enrolled key. |
| Destination and DNS | `PERMIT_OPEN` accepts exact space-separated `host:port` entries, including `[IPv6]:port`. The allowlist matches the name the client requests. When it matches a DNS name, the bastion then resolves that name, so a changed DNS answer can change the address reached. Use literal IPs or trusted DNS with egress filtering where the address is security-sensitive. |
| Protocol | Each allowed endpoint accepts a TCP byte stream. The bastion does not inspect it to require SSH. The client must verify the destination's identity. |
| Reverse listeners | `PERMIT_LISTEN=none` by default. To allow a loopback listener **inside the container**, set `PERMIT_LISTEN=localhost:4444` and use `ssh -N -o ExitOnForwardFailure=yes -R localhost:4444:127.0.0.1:8080 bastion`. Here the client connects the reverse stream to port 8080 on the workstation. |
| Audit and source IP | `docker compose logs bastion` shows OpenSSH authentication and connection events. The bastion does not record destination shell commands or session contents. A destination sees the bastion's egress address, commonly the Docker host on a separate subnet or the container's bridge address on the same host. Verify it in the destination log before writing firewall rules. |

OpenSSH starts with three capabilities to chroot its pre-authentication process and switch UIDs and GIDs. Compose enables `no-new-privileges`, mounts the root filesystem read-only and places runtime files on tmpfs. Shells, command execution, SFTP, PTY, agent, X11, tunnel-device and Unix-socket forwarding are disabled at the bastion. [Server policy](../sshd_config) · [OpenSSH PermitOpen](https://man.openbsd.org/sshd_config#PermitOpen)

## Host identity

Bastion creates its hybrid private host key in the named `host-keys` volume on first start. Back up that volume securely. Treat a backup as a private key. Normal container recreation retains the key when the Compose project name and volume stay the same.

**`docker compose down -v` deletes the named volume and the persisted host key.** The next start generates a different identity. Changing the project name can also select a different volume. For planned rotation, distribute the new host key through a trusted management channel. For an unexpected change, investigate the volume and verify the fingerprint before updating clients.

## Updates and rollback

| Image reference | Use |
| --- | --- |
| `ghcr.io/terjekv/bastion@sha256:<index-digest>` | Pin the exact AMD64/ARM64 release in production. |
| `:2.0.0` or another published version | Select a specific stable release. Its notes record the deployable digest. |
| `:latest` | Follow the newest promoted stable release. |
| `:edge` | Follow verified builds of current `main`, including weekly clean package rebuilds. |
| `:build-<run-id>-<attempt>` | Identify one tested CI candidate and its source commit. |

Copy the desired digest from the GitHub release into `BASTION_IMAGE` in `.env`. Record the previous digest. Run `docker compose pull && docker compose up -d`, then repeat the host identity and jump checks. To roll back, restore the previous digest and repeat the same commands with the existing host-key volume. [Stable releases](https://github.com/terjekv/bastion/releases)

Dependabot checks the base image and workflow dependencies weekly. Clean scheduled builds refresh Alpine packages between base updates. A stable promotion selects a tested digest; deployed containers receive it when the operator pulls and recreates them. GitHub may disable the schedule after 60 days of repository inactivity. [Release procedure](releasing.md) · [GitHub scheduling behavior](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule)

## Inspect the published SBOM and provenance

From the configured Compose project, inspect the pinned image index and its per-platform attestations using Docker Buildx. The SBOM lists software in the image in SPDX format; the provenance describes the build. Use `linux/amd64` in place of `linux/arm64` to inspect the other architecture.

```sh
image=$(docker compose config --images)
docker buildx imagetools inspect "$image"
docker buildx imagetools inspect --format '{{json (index .SBOM "linux/arm64").SPDX}}' "$image"
docker buildx imagetools inspect --format '{{json (index .Provenance "linux/arm64")}}' "$image"
```

Compare the index digest with the digest in the release notes. These commands read the attached metadata. [Docker Buildx inspection reference](https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/)
