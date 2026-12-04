# Protect a vendor-maintained SSH server

Both examples use the [quick start](../README.md#quick-start). Enroll each person's hybrid key under their bastion username. Keep the appliance's user identity on the workstation and verify the appliance host key through its console or a trusted existing record. The workstation runs both SSH clients. Nothing needs to be installed in the appliance's SSH service.

## Same-host appliance

Choose this layout when the NAS has a suitable Linux container runtime. In the example, the NAS owns `192.168.1.20`, its native SSH server listens there on port 22, and its Bastion container is published on port 22222. The outer hybrid connection covers the physical LAN. Once Bastion unwraps it, the inner, potentially classical SSH traffic needs to travel only across the virtual bridge to the NAS's own network stack.

Use the named-enrollment image from the quick start and edit these entries in `.env` on the NAS. Run `docker compose up -d` to apply them.

```dotenv
BIND_ADDRESS=192.168.1.20
BIND_PORT=22222
PERMIT_OPEN=192.168.1.20:22
PERMIT_LISTEN=none
```

**Use a host-owned address.** With Docker bridge networking, `127.0.0.1:22` inside Bastion refers to the container itself. The native SSH daemon must listen on a NAS address reachable from the bridge. A public hostname that sends traffic out through a router or NAT may put the classical hop back on the wire.

Add these entries to the workstation's `~/.ssh/config`. Substitute the appliance's actual login account and identity file. Pin the bastion's host key under `[192.168.1.20]:22222` and the verified native key under `192.168.1.20` for port 22. These are two distinct host identities even though the IP is the same.

```sshconfig
Host appliance-bastion
    HostName 192.168.1.20
    Port 22222
    User alice
    IdentityFile ~/.ssh/id_bastion
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    KexAlgorithms mlkem768x25519-sha256
    HostKeyAlgorithms ssh-mldsa44-ed25519
    PubkeyAcceptedAlgorithms ssh-mldsa44-ed25519,ssh-mldsa44-ed25519-cert
    ForwardAgent no

Host legacy-nas
    HostName 192.168.1.20
    Port 22
    User nas-admin
    IdentityFile ~/.ssh/id_nas
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    ProxyJump appliance-bastion
```

Use your enrolled bastion username in `Host appliance-bastion` and your native appliance login in `Host legacy-nas`. A [2FA deployment](two-factor.md) also prompts for the bastion user's code. A password-only NAS can use `PreferredAuthentications password` in the destination stanza. A classical destination using standard client algorithms needs no exception. If a vendor requires a disabled algorithm, enable only that algorithm for that destination. Keep both host keys pinned. [OpenSSH legacy options](https://www.openssh.org/legacy.html)

1. Test an independent recovery path, such as a local console or separately restricted management interface, before changing the NAS firewall.
2. Allow the administrator's LAN or VPN to reach TCP 22222. Connect with `ssh -vv legacy-nas`. In the native SSH log, identify the actual bridge source of the successful appliance login.
3. On the NAS, allow native TCP 22 from Bastion's bridge address or a dedicated, access-controlled container subnet. Container addresses can change on recreation. If you allow a subnet, reserve it for trusted workloads. Deny untrusted sources, including direct WAN forwards and applicable IPv6 paths.
4. Open a fresh jump session. From a workstation that should reach the NAS only through the bastion, confirm `ssh legacy-nas` succeeds and `nc -vz -w 3 192.168.1.20 22` fails. Check the NAS routing table (for example, `ip route get 192.168.1.20` on Linux) for local delivery and confirm the bridge source in its log. Repeat after a firewall, runtime or network change.

Even in this layout, the host and its virtual network can observe the classical SSH packets. Scope any warning exception to this destination only after confirming the path. [Check both handshakes](compatibility.md#verify-a-live-connection) · [Synology Container Manager walkthrough](synology.md)

## Separate management host

Use this layout for a NAS without a suitable container runtime, a switch, or another embedded appliance. Suppose the Docker host owns `10.20.0.10` on the admin VPN and `10.30.0.10` on the management VLAN, and the appliance listens at `10.30.0.40:22`. On the Docker host, set the following in `.env` and apply with `docker compose up -d`.

```dotenv
BIND_ADDRESS=10.20.0.10
BIND_PORT=22222
PERMIT_OPEN=10.30.0.40:22
PERMIT_LISTEN=none
```

On the workstation, use the two SSH stanzas above with `HostName 10.20.0.10` for the bastion and `HostName 10.30.0.40` for the appliance. Give the latter its own alias, such as `vlan-nas`. Pin the host keys under `[10.20.0.10]:22222` and `10.30.0.40`, respectively.

Allow admin VPN clients to reach the bastion on TCP 22222. Restrict native SSH on the appliance or management firewall to Bastion's observed egress source, normally `10.30.0.10` with Docker's default masquerading. Test a recovery path first. Check that `ssh vlan-nas` succeeds and a direct connection from the same workstation to `10.30.0.40:22` is blocked.

Here the inner SSH connection **crosses the management VLAN**. Anyone able to record it there sees the protection negotiated with the appliance. Keep the weak-key-exchange warning enabled on this path and keep vendor firmware current. Scope any client compatibility settings to the appliance's own host entry. [OpenSSH ProxyJump](https://man.openbsd.org/ssh_config#ProxyJump) · [OpenSSH legacy compatibility](https://www.openssh.org/legacy.html)

## Published ports and firewalls

`BIND_ADDRESS` selects where Docker publishes the bastion. Firewall policy must also control who can connect to the published port and the appliance's native SSH port. Docker Engine releases before 28.0.0 can expose a port published to localhost to peers on the same layer-2 network. This matters especially on appliances with a vendor-supplied Docker engine. Check actual reachability from a disallowed LAN/VPN client, including IPv6 where enabled. [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/)
