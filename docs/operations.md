# Operating Bastion

## Access and forwarding

The deployment uses the root [Compose file](../docker-compose.yml) and [.env.example](../.env.example). `BASTION_IMAGE` selects the image. `BIND_ADDRESS` and `BIND_PORT` select the published host socket. `PERMIT_OPEN` and `PERMIT_LISTEN` control the gateway's forwarding policy. After editing `.env`, run `docker compose up -d` to recreate the service with the new settings.

| Control | Operational boundary |
| --- | --- |
| Authorized users | In the default key-only mode, put one hybrid public key per line in `access/authorized_keys` for the shared `bastion` account. The optional [2FA deployment](two-factor.md) uses named accounts. Both modes apply the deployment's destination allowlist. Each destination enforces its own accounts and permissions. |
| User certificates | For key-only mode, put trusted hybrid CA public keys in `access/trusted_user_ca_keys` and issue certificates with principal `bastion`. In 2FA mode, use `access/user_ca.pub` and the person's gateway username as principal. Keep the signing key on the CA system. |
| Revocation and expiry | Removing a CA removes that trust path for **all** its certificates. The image has no configured OpenSSH Key Revocation List (KRL) for revoking an individual certificate. Expiry prevents a new authentication, but an established connection can continue forwarding. Check for other authorization paths, including a directly enrolled key. |
| Applying access changes | Bastion copies the mounted public files into `/run` at startup. Use mode 0755 on `access/` and 0644 on its public files. After changing a key or CA, run `docker compose restart bastion`. The restart reloads access files and disconnects existing clients. |
| Destination and DNS | `PERMIT_OPEN` accepts exact space-separated `host:port` entries, including `[IPv6]:port`. The allowlist matches the name the client requests. When it matches a DNS name, the gateway then resolves that name, so a changed DNS answer can change the address reached. Use literal IPs or trusted DNS with egress filtering where the address is security-sensitive. |
| Protocol | Each allowed endpoint accepts a TCP byte stream. The gateway does not inspect it to require SSH. The client must verify the destination's identity. |
| Reverse listeners | `PERMIT_LISTEN=none` by default. To allow a loopback listener **inside the container**, set `PERMIT_LISTEN=localhost:4444` and use `ssh -N -o ExitOnForwardFailure=yes -R localhost:4444:127.0.0.1:8080 bastion`. Here the client connects the reverse stream to port 8080 on the workstation. |
| Audit and source IP | `docker compose logs bastion` shows OpenSSH authentication and connection events. The gateway does not record destination shell commands or session contents. A destination sees the gateway's egress address, commonly the Docker host on a separate subnet or the container's bridge address on the same host. Verify it in the destination log before writing firewall rules. |

OpenSSH starts with three capabilities to chroot its pre-authentication process and switch UIDs and GIDs. Compose enables `no-new-privileges`, mounts the root filesystem read-only and places runtime files on tmpfs. Shells, command execution, SFTP, PTY, agent, X11, tunnel-device and Unix-socket forwarding are disabled at the gateway. [Server policy](../sshd_config) · [OpenSSH PermitOpen](https://man.openbsd.org/sshd_config#PermitOpen)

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
