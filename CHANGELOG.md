# Changelog

## Unreleased

- Added optional, deployment-wide two-factor authentication for named gateway accounts. Each new SSH connection requires a hybrid key or certificate and a personal TOTP code. Administrators enroll authenticators through a private console QR code. The default deployment continues to accept hybrid keys and certificates for the shared account.

## 2.0.1 — 2026-12-04

- Added a digest-pinned deployment example, a threat model, and guides for client verification, host-local and management-VLAN appliance access, operations and troubleshooting. The Synology Container Manager walkthrough is unverified on DSM hardware.
- Enabled private vulnerability reporting and documented the reporting channel in [SECURITY.md](SECURITY.md).

## 2.0.0 — 2026-12-04

### Breaking changes

- The gateway now requires hybrid post-quantum SSH for key exchange, host identity and user authentication. Use OpenSSH 10.6p2 or newer and enroll a new `mldsa44-ed25519` user key or certificate.
- The `bastion` account now accepts forwarding connections only. Shells, remote commands, SFTP and agent forwarding are disabled. Configure `PERMIT_OPEN` for each reachable destination and `PERMIT_LISTEN` for any reverse listener.
- The container listens on port 2222. Compose publishes it on `127.0.0.1:22222` by default. Public access files now live under `./access/`. On first deployment, obtain the new hybrid host public key through the Docker console and distribute it to clients.

### Packaging and updates

- One GHCR image supports Linux AMD64 and ARM64. Each architecture passes native SSH integration tests and vulnerability scans before publication. Releases include per-platform SBOMs and build provenance.
- The Alpine base is pinned by digest. Weekly clean builds pick up package fixes, and Dependabot checks the base image and GitHub Actions.
- The runtime image includes the OpenSSH server and key generator. Compose uses a read-only root filesystem, restricted capabilities and a persistent host-key volume.

The [deployment guide](README.md) covers key enrollment, destination allowlists, deployment by digest and rollback.
