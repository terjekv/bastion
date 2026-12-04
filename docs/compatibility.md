# Client and runtime compatibility

## Check the workstation client

Run these with the SSH binary that will make the connection. Each query should print one exact match.

```sh
ssh -V
ssh -Q kex | grep -Fx mlkem768x25519-sha256
ssh -Q key | grep -Fx ssh-mldsa44-ed25519
```

OpenSSH 10.6 enabled the final hybrid signature identifier. Portable 10.6p2 also enabled it for CA signatures. The older experimental name ending in `@openssh.com` does not match Bastion's policy. The queries check implementation support. OS crypto policies, SSH configuration and available credentials also affect a real connection. On macOS or RHEL, check the installed binary and effective policy before assuming support from an OS version. [OpenSSH 10.6](https://www.openssh.org/txt/release-10.6) · [OpenSSH 10.6p2](https://www.openssh.org/txt/release-10.6p2)

| Client or runtime | Check performed | Result |
| --- | --- | --- |
| Alpine OpenSSH 10.6p2 client and server | Raw hybrid key and hybrid CA-signed user certificate through Bastion v2.0.0 | Passed on native AMD64 and ARM64. |
| Ubuntu 24.04.5, Docker Engine 28.0.4 | Release CI started the Compose deployment, exercised its forwarding policy and checked persistent identity | Passed on native AMD64 and ARM64. [Release CI](https://github.com/terjekv/bastion/actions/runs/47350339646) |
| Docker Desktop Linux ARM64 VM, Engine 29.9.2, Compose 5.6.1 | Same-host Linux forwarding using the published image, a private bridge and a classical-only SSH daemon bound to a host-owned bridge address | Passed. The native daemon observed the bastion's bridge source. |
| macOS system client reporting OpenSSH 10.5p1 | Exact algorithm preflight | ML-KEM key exchange available. Hybrid signature name was experimental, so this binary fails the bastion preflight. |
| RHEL clients and vendor crypto policies | No platform-specific test recorded | Run the preflight and live handshake checks on the actual workstation. |
| Synology DSM / Container Manager, including DS1823xs+ | No device test recorded | Unverified. [DSM guide and acceptance checks](synology.md) |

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
