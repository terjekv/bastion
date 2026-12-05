# Client and runtime compatibility

## Check the workstation client

**The default macOS setup uses Homebrew OpenSSH.** Apple's tested OpenSSH 10.5p1 supports the key exchange but only the experimental hybrid signature name. Its system agent also lacks support for the final hybrid key type, including keys generated elsewhere. Run `command -v ssh ssh-keygen ssh-agent ssh-add` in the terminal you will connect from. All four paths should point into Homebrew for the default setup. [macOS client and agent setup](../README.md#quick-start) · [Homebrew OpenSSH](https://formulae.brew.sh/formula/openssh)

The running agent is selected by `SSH_AUTH_SOCK`. If `ssh-add` refuses the key or signing fails, start the Homebrew agent with `eval "$(ssh-agent -s)"` after setting `PATH`, then load the private key with `ssh-add ~/.ssh/id_bastion`. Compare `ssh-add -l` with `ssh-keygen -lf ~/.ssh/id_bastion.pub` and test the login from the same shell. If your SSH config sets `IdentityAgent` for the bastion, make sure it uses the Homebrew agent socket too.

Run these checks on the workstation. Each algorithm query should print one exact match.

```sh
ssh -V
ssh -Q kex | grep -Fx mlkem768x25519-sha256
ssh -Q key | grep -Fx ssh-mldsa44-ed25519
```

OpenSSH 10.6 enabled the final hybrid signature identifier. Portable 10.6p2 also enabled it for CA signatures. The older experimental name ending in `@openssh.com` requires Bastion's opt-in experimental key policy. The queries check implementation support. OS crypto policies, SSH configuration and available credentials also affect a real connection. On macOS or RHEL, check the installed binary and effective policy before assuming support from an OS version. [OpenSSH 10.6](https://www.openssh.org/txt/release-10.6) · [OpenSSH 10.6p2](https://www.openssh.org/txt/release-10.6p2)

To migrate an experimental key to the default policy, generate a fresh key under a new filename with the updated `ssh-keygen`. The algorithm name is encoded inside the key. Enroll the new public key under your bastion username and point the bastion's `IdentityFile` at its private half.

| Client or runtime | Check performed | Result |
| --- | --- | --- |
| Alpine OpenSSH 10.6p2 client and server | Raw hybrid key and hybrid CA-signed user certificate through Bastion v2.0.0 | Passed on native AMD64 and ARM64. |
| Ubuntu 24.04.5, Docker Engine 28.0.4 | Release CI started the Compose deployment, exercised its forwarding policy and checked persistent identity | Passed on native AMD64 and ARM64. [Release CI](https://github.com/terjekv/bastion/actions/runs/47350339646) |
| Docker Desktop Linux ARM64 VM, Engine 29.9.2, Compose 5.6.1 | Same-host Linux forwarding using the published image, a private bridge and a classical-only SSH daemon bound to a host-owned bridge address | Passed. The native daemon observed the bastion's bridge source. |
| Docker Desktop Engine 29.9.2, native ARM64 and emulated AMD64 bastion, native ARM64 destination | Test profile returned `EINVAL` when sshd tried to install a filter | The default sandbox refused the connection. The resource-limit sandbox passed hybrid key and certificate login, TOTP, forwarding policy and runtime enrollment on both builds. |
| macOS system client reporting OpenSSH 10.5p1 | Exact algorithm preflight | ML-KEM key exchange available. Hybrid signature name was experimental, so the default-policy preflight fails. |
| macOS system OpenSSH 10.5p1 and Apple ssh-agent | Pinned experimental host key, named experimental user key and ProxyJump to a separate SSH server | Passed in a container test using experimental keys and the DSM sandbox setting. |
| RHEL clients and vendor crypto policies | No platform-specific test recorded | Run the preflight and live handshake checks on the actual workstation. |
| Synology DSM, x86_64 | Named key login through Container Manager with `BASTION_SANDBOX=rlimit`, followed by an SSH login to an allowed LAN destination via ProxyJump | Passed on physical NAS hardware. [DSM deployment guide](synology.md) |

## Use an experimental Mac key

Starting with v3.1.0, Bastion can accept a raw `ssh-mldsa44-ed25519@openssh.com` key on the same port as current clients. It uses Alpine's current OpenSSH source with an additional key identifier. Signing and verification use OpenSSH's ML-DSA-44 and Ed25519 implementation and require both signatures. The bastion still requires hybrid ML-KEM/X25519 key exchange. Certificate and CA algorithms follow the existing final-format policy. [Experimental signature specification](https://www.ietf.org/archive/id/draft-miller-sshm-mldsa44-ed25519-composite-sigs-00.html#section-4.4.2) · [OpenSSH 10.6 release notes](https://www.openssh.org/txt/release-10.6)

1. **On the Mac**, check that `/usr/bin/ssh -Q key` lists the exact experimental identifier. Reuse your existing experimental key, or generate one with `/usr/bin/ssh-keygen -t mldsa44-ed25519 -f ~/.ssh/id_bastion_experimental`. In a shell connected to Apple's agent, run the following with your key's actual filename:

   ```sh
   /usr/bin/ssh-add ~/.ssh/id_bastion_experimental
   /usr/bin/ssh-add -T ~/.ssh/id_bastion_experimental.pub
   ```

2. **On the bastion**, append the whole public key line to `access/users/alice/authorized_keys` for the intended user. In Compose set `BASTION_EXPERIMENTAL_KEYS=yes` in `.env`, or set `BASTION_EXPERIMENTAL_KEYS: "yes"` under the service's `environment` in the DSM project YAML. Recreate the service to apply the change. Keep the existing project and host-key volume. Standard clients continue using their original host key.

3. **Pin the experimental host identity.** On first enablement, the bastion generates a separate host key in its persistent volume. In a trusted container terminal, obtain the public key:

   ```sh
   /usr/local/libexec/bastion/compat/ssh-keygen -y -f /var/lib/bastion/host-keys/ssh_host_mldsa44_ed25519_experimental_key
   ```

   Add a line to the Mac's `~/.ssh/known_hosts` containing `[192.0.2.10]:22222`, a space and the complete output. Substitute your NAS address and published port.

4. **Connect with the bundled client.** Set the algorithms in the bastion's own `~/.ssh/config` stanza. Substitute your enrolled username and private key path.

   ```sshconfig
   Host dsm-bastion-old-mac
       HostName 192.0.2.10
       Port 22222
       User alice
       IdentityFile ~/.ssh/id_bastion_experimental
       IdentitiesOnly yes
       StrictHostKeyChecking yes
       KexAlgorithms mlkem768x25519-sha256
       HostKeyAlgorithms ssh-mldsa44-ed25519@openssh.com
       PubkeyAcceptedAlgorithms ssh-mldsa44-ed25519@openssh.com
   ```

   Test `/usr/bin/ssh -v -N dsm-bastion-old-mac`, then use `/usr/bin/ssh -J dsm-bastion-old-mac deploy@192.0.2.20` with your allowed destination. TOTP deployments also require the enrolled user's code. When all users have migrated, set `BASTION_EXPERIMENTAL_KEYS=no` and recreate the container to return to the default policy.

## Verify a live connection

For the appliance example, run `ssh -vv legacy-nas`. ProxyJump starts another SSH process, so verbose output can include **both** negotiations. To isolate the bastion, run `ssh -vv -N appliance-bastion`. Look for the following lines and successful public-key authentication. End the idle connection with Ctrl-C.

```text
kex: algorithm: mlkem768x25519-sha256
kex: host key algorithm: ssh-mldsa44-ed25519
```

A classical-only destination can produce `WARNING: connection is not using a post-quantum key exchange algorithm` even when the bastion negotiated both algorithms above. The message concerns **key exchange** on the connection that emitted it. The destination still authenticates itself with its own host key.

For a verified [same-host deployment](appliances.md#same-host-appliance), an operator may elect to silence just that destination's key-exchange warning. Add the last line to the **existing** destination stanza in the workstation config.

```sshconfig
Host legacy-nas
    ProxyJump appliance-bastion
    WarnWeakCrypto no-pq-kex
```

The setting only changes the warning. Keep warnings enabled on the bastion, in global client settings and for a classical hop crossing a management network. [OpenSSH WarnWeakCrypto](https://man.openbsd.org/ssh_config#WarnWeakCrypto)
