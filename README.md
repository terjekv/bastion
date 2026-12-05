# Bastion

[![Image CI](https://github.com/terjekv/bastion/actions/workflows/image.yml/badge.svg?branch=main)](https://github.com/terjekv/bastion/actions/workflows/image.yml)
[![Stable release](https://img.shields.io/github/v/release/terjekv/bastion?label=stable)](https://github.com/terjekv/bastion/releases/latest)

Bastion provides forwarding-only SSH access to existing systems over a hybrid post-quantum connection. Use it on a NAS to protect remote access to its vendor SSH server, at the entrance to a management VLAN serving older switches, or as a certificate-authenticated entry point while upgrading an SSH fleet.

OpenSSH enforces hybrid key exchange, host and user authentication, and CA signatures at the bastion. The Linux AMD64 and ARM64 image runs with restricted capabilities. A new deployment denies all forwards. Once a destination is allowed, the workstation logs in to that destination with its own account and keys. Bastion offers no shell, command execution or file transfer endpoint. [OpenSSH's post-quantum motivation](https://www.openssh.org/pq.html) · [Hybrid signatures](https://www.openssh.org/txt/release-10.6)

## Threat model

With `ProxyJump`, the workstation makes **two SSH connections**. Bastion terminates the outer one and transports the encrypted bytes of the inner one over TCP. The destination terminates the inner session. When the workstation verifies the destination's host key, Bastion can observe the destination, timing and traffic volume, but ordinarily cannot read commands, files or other session plaintext.

| Threat | What Bastion protects |
| --- | --- |
| Record the bastion connection now and decrypt it later | The outer connection requires hybrid ML-KEM/X25519 key exchange. |
| Impersonate the bastion or forge a bastion user key or certificate using a quantum computer | Hybrid ML-DSA/Ed25519 signatures protect both identities and CA signatures. Clients must verify the bastion's host key. Stolen private keys remain usable. |
| Record the inner SSH traffic after it leaves Bastion | That traffic has the encryption negotiated with the destination. A classical session crossing a management VLAN can still be recorded there. |
| Reach an internal SSH server without authenticating to Bastion | The bastion requires authentication. A firewall must block direct access to the destination, which also enforces its own login policy. |
| Forward arbitrary TCP traffic | Forwarding is denied by default. Enrolled users can connect to explicitly allowed endpoints. A permitted port can carry any TCP protocol. |
| Compromise the destination appliance or Docker host | Bastion provides no protection against either compromise. The destination handles plaintext, and a Docker host administrator controls the bastion and its keys. |

## Quick start

This example runs Docker and the SSH client on the same workstation, with Bastion bound to loopback. For a remote bastion, keep the private key on the workstation and transfer only its public half. Use the appliance guides below for network placement.

**1. Set up the workstation client and agent.** For the default bastion policy on macOS, install Homebrew OpenSSH **even if you already have a compatible key**. The tested Apple client and system agent support the older experimental identifier. Administrators can opt in to that format for Macs using the bundled tools. For the default setup, put Homebrew first on your path so the client, key tools and ProxyJump use it. [Experimental Mac key setup](docs/compatibility.md#use-an-experimental-mac-key) · [Homebrew OpenSSH](https://formulae.brew.sh/formula/openssh)

```sh
brew install openssh
export PATH="$(brew --prefix openssh)/bin:$PATH"
eval "$(ssh-agent -s)"
```

Run the agent command once for this shell session. It starts Homebrew's agent and sets `SSH_AUTH_SOCK` for subsequent commands. Add the `export PATH` line to `~/.zshrc` for future terminals. If a session manager already starts your SSH agent, configure it to launch Homebrew's `ssh-agent` and expose that socket to your shell. Switching `PATH` alone leaves an existing system agent selected.

On all workstations, use OpenSSH 10.6p2 or newer as the tested baseline. Both algorithm queries below should print an exact match. [Client verification and tested platforms](docs/compatibility.md)

```sh
ssh -V
ssh -Q kex | grep -Fx mlkem768x25519-sha256
ssh -Q key | grep -Fx ssh-mldsa44-ed25519
```

**2. Enroll each bastion user.** The administrator creates one directory under `access/users/` for each person. Use `alice` below as an example and give each user their own hybrid key. Keep the private key on the workstation and protect it with a passphrase. Each line in Alice's `authorized_keys` authorizes a key for her account. Certificate enrollment and migration from the shared login are covered in [operations](docs/operations.md#named-enrollment).

```sh
git clone https://github.com/terjekv/bastion.git
cd bastion
cp .env.example .env
mkdir -p ~/.ssh access/users/alice
chmod 0755 access access/users access/users/alice
ssh-keygen -t mldsa44-ed25519 -f ~/.ssh/id_bastion
install -m 0644 ~/.ssh/id_bastion.pub access/users/alice/authorized_keys
```

On the Mac, load the private key into the Homebrew agent from the same terminal. The last command asks that agent to sign and verify a test message with the enrolled key. It exits successfully and prints nothing when the key works. [OpenSSH ssh-add](https://man.openbsd.org/ssh-add#T)

```sh
ssh-add ~/.ssh/id_bastion
ssh-add -T ~/.ssh/id_bastion.pub
```

**3. Allow one destination and start Bastion.** The example environment pins the published multi-platform image by digest. Set `PERMIT_OPEN` in `.env` to a destination reachable from the container, such as `10.30.0.40:22`. To require a personal code as well as the enrolled key, enable the [TOTP overlay](docs/two-factor.md) before starting.

```sh
docker compose pull
docker compose up -d
docker compose logs bastion
```

**4. Pin the bastion's host key.** Once the log shows `Server listening`, read the public key through the trusted Docker console. For this local example, enroll it on the workstation under the published address and port.

```sh
host_key=$(docker compose exec -T bastion ssh-keygen -y -f /var/lib/bastion/host-keys/ssh_host_mldsa44_ed25519_key) &&
  printf '[127.0.0.1]:22222 %s\n' "$host_key" >> ~/.ssh/known_hosts
```

**5. Connect.** Add this block to the workstation's `~/.ssh/config`. Pin the destination's own host key using its console or another trusted record. Replace the example account and IP below with your destination's values. The IP must match the entry in `PERMIT_OPEN`.

```sshconfig
Host bastion
    HostName 127.0.0.1
    Port 22222
    User alice
    IdentityFile ~/.ssh/id_bastion
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    KexAlgorithms mlkem768x25519-sha256
    HostKeyAlgorithms ssh-mldsa44-ed25519
    PubkeyAcceptedAlgorithms ssh-mldsa44-ed25519,ssh-mldsa44-ed25519-cert
    ForwardAgent no
```

```sh
ssh -o StrictHostKeyChecking=yes -J bastion deploy@10.30.0.40
```

A plain `ssh bastion` authenticates and then exits when the bastion refuses the shell request. The client chooses each forwarding destination. For a shorter login command, set `ProxyJump bastion` in the destination's SSH config entry and run `ssh` with that entry's name.

## Protect a legacy appliance

| Placement | Where the appliance's SSH traffic travels | Deployment guide |
| --- | --- | --- |
| Bastion runs on the NAS | The classical inner connection can stay on the NAS's virtual bridge and host network stack. | [Same-host appliance](docs/appliances.md#same-host-appliance) · [Synology Container Manager and DSM sandbox settings](docs/synology.md) |
| Bastion runs on a separate management host | The inner connection crosses the physical management network with the appliance's negotiated encryption. | [Separate management host](docs/appliances.md#separate-management-host) |

Restrict direct access to the appliance in both deployments. On Docker Engine **older than 28.0.0**, even a port published to localhost can be reachable by other hosts on the same layer-2 segment. Enforce firewall policy and verify reachability from the networks you intend to exclude. [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/)

## Operations

- [Access, certificates, forwarding limits and logs](docs/operations.md#access-and-forwarding)
- [Image updates, rollback, host keys and attestation inspection](docs/operations.md#updates-and-rollback)
- [Troubleshooting](docs/troubleshooting.md) · [Private vulnerability reporting](SECURITY.md)
- [Changelog](CHANGELOG.md) · [Building from source, testing and cutting a release](docs/releasing.md)
