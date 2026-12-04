# Bastion

A forwarding-only OpenSSH jump host for Linux AMD64 and ARM64. The gateway requires hybrid post-quantum SSH for key exchange, host identity, user keys, and certificate authorities. Forwarding is closed until an operator lists a destination.

## Run locally

Use OpenSSH 10.6p2 or newer on the client. Generate a passphrase-protected key on your workstation and copy its public half into the access directory.

```sh
mkdir -p ~/.ssh access
chmod 0755 access
ssh-keygen -t mldsa44-ed25519 -f ~/.ssh/id_bastion
install -m 0644 ~/.ssh/id_bastion.pub access/authorized_keys
docker build -t bastion:local .
```

Set the hosts and ports the gateway may reach in a project-local `.env`. Supply DNS names or addresses reachable **from the container**. The SSH client's destination name must match the allowlist entry.

```dotenv
PERMIT_OPEN=app.internal.example:22
```

Start the gateway. It listens on the host's loopback interface at port 22222 by default. Once the logs show `Server listening`, read the host public key through the trusted Docker console and add it to the client's known hosts before connecting.

```sh
docker compose up -d
docker compose logs bastion
```

```sh
host_key=$(docker compose exec -T bastion ssh-keygen -y -f /var/lib/bastion/host-keys/ssh_host_mldsa44_ed25519_key)
printf '[127.0.0.1]:22222 %s\n' "$host_key" >> ~/.ssh/known_hosts
```

Add the jump host to `~/.ssh/config`. Your destination uses its own SSH account, identity, and trusted host key.

```sshconfig
Host bastion
    HostName 127.0.0.1
    Port 22222
    User bastion
    IdentityFile ~/.ssh/id_bastion
    IdentitiesOnly yes
    StrictHostKeyChecking yes
```

```sh
ssh -J bastion deploy@app.internal.example
```

For a remote deployment, set `BIND_ADDRESS` and optionally `BIND_PORT` in `.env`. Use the corresponding hostname and port in the client's configuration and known-hosts entry. The named `host-keys` volume holds the gateway's private identity. Back it up securely and keep it when recreating the service.

## Access and forwarding policy

- **User keys.** Put one hybrid public key per line in `access/authorized_keys`. For CA authentication, put the hybrid CA's public key in `access/trusted_user_ca_keys`. Either file can be used alone. Make the directory traversable and the public files readable by the container (typically modes 0755 and 0644). Issue time-limited hybrid user certificates with the principal `bastion`. Keep the CA private key on the signing system. Each startup snapshots the mounted public files with trusted ownership. Run `docker compose restart bastion` after adding or revoking a credential. This also closes existing connections.
- **Destinations.** `PERMIT_OPEN` accepts space-separated literal `host:port` entries, including `[IPv6]:port`. It defaults to `none`. A jump host does not require agent forwarding. Shells, command execution, SFTP, agent, X11, tunnel-device and Unix-socket forwarding are disabled.
- **Reverse tunnels.** `PERMIT_LISTEN` defaults to `none`. For an explicit loopback listener inside the gateway, set it to `localhost:4444` and run `ssh -N -o ExitOnForwardFailure=yes -R localhost:4444:127.0.0.1:8080 bastion`. Run `docker compose up -d` after changing either forwarding list.
- **Cryptography.** The gateway requires `mlkem768x25519-sha256` key exchange and `ssh-mldsa44-ed25519` signatures. A ProxyJump connection has two SSH handshakes. Configure the destination server and client for hybrid SSH as well when both hops require it.
- **Container privileges.** OpenSSH starts with the privileges needed to chroot its pre-authentication process and switch UIDs and GIDs. Compose grants those three capabilities, enables `no-new-privileges`, and mounts the root filesystem read-only. Runtime files live in `/run` on tmpfs.

## Protect a legacy appliance

A Synology or QNAP NAS, an older switch, or another embedded Linux appliance may run a vendor-maintained SSH server that supports only classical cryptography. Put Bastion on a separate, maintained host with access to the appliance's management network. The admin workstation runs the modern SSH client. The appliance keeps its own SSH server, account and host key.

For example, suppose the Docker host has `10.20.0.10` on the admin VPN and `10.30.0.10` on the management VLAN. The NAS listens at `10.30.0.40:22`. After enrolling the workstation's hybrid public key as described above, set these values in Bastion's `.env` and apply them with `docker compose up -d`.

```dotenv
BIND_ADDRESS=10.20.0.10
BIND_PORT=22222
PERMIT_OPEN=10.30.0.40:22
```

Allow admin VPN clients to reach the gateway on TCP 22222. On the appliance or management firewall, allow SSH only from the gateway's management-side source address. With the default Docker bridge this will normally be the Docker host's egress address (`10.30.0.10` here). Confirm it in the appliance's connection log before enforcing the rule. Close any direct WAN port forward and apply the same access policy to IPv6 if enabled.

On the workstation, pin the gateway's host key under `[10.20.0.10]:22222` using the trusted Docker console, and verify the NAS host key through its console or an existing trusted record. Add both entries to `known_hosts`. Use the NAS account and identity already enrolled on the appliance in the second stanza.

```sshconfig
Host appliance-gate
    HostName 10.20.0.10
    Port 22222
    User bastion
    IdentityFile ~/.ssh/id_bastion
    IdentitiesOnly yes
    StrictHostKeyChecking yes

Host legacy-nas
    HostName 10.30.0.40
    Port 22
    User nas-admin
    IdentityFile ~/.ssh/id_nas
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    ProxyJump appliance-gate
```

Run `ssh legacy-nas`. After applying the firewall rules, verify that this succeeds and that a direct connection from the same workstation (`nc -vz -w 3 10.30.0.40 22`) is blocked.

The workstation negotiates two SSH sessions. Its connection to Bastion uses hybrid post-quantum SSH. Inside that tunnel, the workstation authenticates directly to the NAS. Traffic on the management VLAN has the protection negotiated with the appliance, which can still be classical. Keep vendor firmware current. If the appliance needs a client compatibility exception, scope it to its own `Host` stanza. [OpenSSH ProxyJump](https://man.openbsd.org/ssh_config#ProxyJump) · [OpenSSH legacy compatibility](https://www.openssh.org/legacy.html)

## Deploy and update

The `Bastion image` workflow builds on native AMD64 and ARM64 runners. Each image must pass the SSH integration suite and Trivy scans. A successful main-branch push or weekly rebuild publishes a multi-platform image to `ghcr.io/terjekv/bastion`, including both SBOMs and build provenance.

| Reference | When to use it |
| --- | --- |
| `@sha256:<index-digest>` | Pin this in production. The same digest selects the correct image on either architecture. |
| `:2.0.0` (example) | Select a stable release. Its GitHub Release records the corresponding digest and changes. |
| `:latest` | Follow the most recent promoted stable release. |
| `:edge` | Try the latest verified build of the current `main`, including scheduled security rebuilds. |
| `:build-<run-id>-<attempt>` | Identify one CI build. Its run summary records the source commit and deployable digest. |

Set `BASTION_IMAGE=ghcr.io/terjekv/bastion@sha256:<index-digest>` in `.env`, then run `docker compose pull && docker compose up -d`. To roll back, restore the previous digest and repeat those commands. Both operations keep the host-key volume.

Dependabot checks the Alpine base image and GitHub Actions weekly. The weekly clean build refreshes installed Alpine packages even when the Dockerfile hasn't changed. GitHub pauses scheduled workflows after 60 days of inactivity in a public repository. Re-enable the workflow under Actions and run it manually if the schedule has paused. [GitHub scheduling behavior](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule)

## Cut a stable release

The hardened series starts at **v2.0.0**. Use a patch version for compatible fixes and security rebuilds, a minor version for compatible features, and a major version for breaking changes to authentication, forwarding, or deployment. Record user-visible changes and upgrade steps in the [changelog](CHANGELOG.md) before pushing the release commit. [Semantic Versioning](https://semver.org/)

1. Select a successful `Bastion image` run on `main`. Copy the source commit, build tag and full multi-platform digest from its summary. A scheduled rebuild can have a new digest at the same commit.
2. Prepare release notes from the changelog entry. End the notes with these two plain-text lines, substituting the values from the selected run. Save the notes to a temporary file.

   ```text
   Candidate: build-<run-id>-<attempt>
   Image: ghcr.io/terjekv/bastion@sha256:<index-digest>
   ```

3. Publish a stable GitHub Release with an unused tag at the selected commit. For example, run `gh release create v2.0.0 --target <full-commit-sha> --title v2.0.0 --notes-file <notes-file> --latest`. Use `--latest=false` for a backport.
4. Check the **Promote stable release** workflow. It verifies the named CI run and digest, then tags that exact image index with the version (for example, `:2.0.0`). It also moves `:latest` when GitHub marks this release as latest. Promotion preserves both architectures and their attestations. Keep published version tags fixed and issue a new patch version for a correction.

## Run the integration tests

Build on your native Linux architecture and run `sh tests/smoke.sh bastion:local`. The suite creates a disposable Compose project, SSH destination, credentials, and host-key volume. It checks the negotiated algorithms, raw key and certificate authentication, forward allowlists, rejection of shell access, CA revocation, and host identity across recreation.
