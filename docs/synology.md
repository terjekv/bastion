# Synology Container Manager on DSM

Bastion can run directly in a Container Manager project on a Synology NAS. A named user and SSH ProxyJump to an allowed destination have been tested on x86_64 DSM hardware. [Container Manager projects](https://kb.synology.com/en-global/DSM/help/ContainerManager/docker_project)

## DSM kernels without seccomp filter support

Use Bastion v3.1.0 or later. Start with the default `seccomp` sandbox. If the SSH connection closes before authentication and the container logs `prctl(PR_SET_SECCOMP): Invalid argument [preauth]`, set `BASTION_SANDBOX=rlimit` and redeploy.

With `rlimit`, OpenSSH chroots the pre-authentication process, drops its privileges and limits its file descriptors, processes and file size. A compromised process can reach more kernel operations because this mode lacks the syscall allowlist. Keep the read-only filesystem, capability restrictions and `no-new-privileges` from Compose. [OpenSSH privilege separation](https://github.com/openssh/openssh-portable/blob/master/README.privsep)

## Set up the Mac and enroll a user

The steps below use the default final-format key policy. To use the bundled macOS OpenSSH 10.5p1 and its agent with an existing experimental key, enable experimental keys, enroll that key in the same directory layout, and follow the experimental host-key pinning and SSH client settings. [Experimental Mac key setup](compatibility.md#use-an-experimental-mac-key)

1. Follow the [macOS quick start](../README.md#quick-start) to install Homebrew OpenSSH, put its binaries first on `PATH`, and start its `ssh-agent` in the connecting shell. Generate a hybrid key with Homebrew's `ssh-keygen` or reuse a key whose public key file has `ssh-mldsa44-ed25519` as its first field. Load its private half with Homebrew's `ssh-add`. Run `ssh-add -T ~/.ssh/id_bastion.pub` (substitute your filename) to confirm the active agent can sign with it.
2. In DSM **File Station**, open the `docker` share. Create `bastion/access/users/alice`, substituting the exact username the person will use on the bastion. Upload their public key as `authorized_keys`. The example file is `/volume1/docker/bastion/access/users/alice/authorized_keys`. For an existing account, append the new public key on its own line and restart the service to reload the file. Keep private keys on the workstation.
3. Ensure the container can traverse the public enrollment directories (0755) and read the key file (0644), including through DSM ACLs. At least one named enrollment is required at startup. [Named enrollment and adding users at runtime](operations.md#named-enrollment)

## Container Manager project

This example publishes the bastion on the NAS at `192.0.2.10:22222` and allows SSH to another LAN host at `192.0.2.20:22`. Substitute your NAS and destination addresses. To reach the NAS's own SSH service, use its bridge-reachable LAN address and native SSH port as the destination. [Same-host appliance setup](appliances.md#same-host-appliance)

1. **Select the image.** Copy the AMD64/ARM64 image reference from the [stable release notes](https://github.com/terjekv/bastion/releases/latest) or use the digest pinned in the [current environment example](https://github.com/terjekv/bastion/blob/main/.env.example). If you mirror it to a private registry, register your mirror in **Container Manager → Registry → Settings → Add** and use the mirrored image reference. [Registry settings](https://kb.synology.com/en-global/DSM/help/ContainerManager/docker_registry)

2. **Prepare the project YAML.** In a checkout of the repository on your workstation, copy `.env.example` to `.env` and set `BASTION_IMAGE` to the reference you selected. Replace the documentation addresses below with the NAS interface and the allowed destination. Include the sandbox setting only for a kernel that needs it.

   ```dotenv
   BIND_ADDRESS=192.0.2.10
   BIND_PORT=22222
   PERMIT_OPEN=192.0.2.20:22
   PERMIT_LISTEN=none
   BASTION_SANDBOX=rlimit
   ```

   Render the repository's Compose file with these values. To also require TOTP, select the TOTP overlay before rendering and enroll each person's phone after startup. [Two-factor setup](two-factor.md)

   ```sh
   docker compose -p bastion --env-file .env config --no-path-resolution > /tmp/bastion-dsm.yml
   ```

   In the result, check the literal `image:` reference, the selected sandbox and `source: ./access`.

3. **Deploy.** In **Container Manager → Project → Create**, set the name to `bastion`, select `docker/bastion` for the project path, and upload the rendered YAML or paste its contents into the editor. Leave the web portal disabled and start the project. For an existing project, use **Details → YAML Configurations** and redeploy to apply a new image or environment. Reuse its project name, host-key volume and any TOTP volume. [Synology project wizard](https://kb.synology.com/en-global/DSM/help/ContainerManager/docker_project)

4. **Check the running container.** In its **Log**, look for `Server listening`. In DSM compatibility mode, also look for `using the OpenSSH rlimit pre-auth sandbox`. Open a container terminal with `/bin/sh` and run:

   ```sh
   echo "$BASTION_SANDBOX"
   ls -l /usr/local/libexec/bastion/sshd-auth
   ssh-keygen -lf /run/bastion/users/alice/authorized_keys
   ssh-keygen -y -f /var/lib/bastion/host-keys/ssh_host_mldsa44_ed25519_key | ssh-keygen -lf -
   ```

   Check the selected sandbox, the executable helper and the fingerprint of Alice's enrolled public key. The last command prints the **bastion host-key fingerprint** for the workstation's first connection. If the helper is missing, correct the image in the project's YAML and redeploy.

## Test both SSH hops

On the workstation, add this entry to `~/.ssh/config`. Set `User` to the enrollment directory name exactly, even if your Mac login or key comment uses a different spelling. Set `IdentityFile` to the corresponding private key.

```sshconfig
Host dsm-bastion
    HostName 192.0.2.10
    Port 22222
    User alice
    IdentityFile ~/.ssh/id_bastion
    IdentitiesOnly yes
```

First run `ssh -v -N dsm-bastion`. Compare the first host-key prompt with the fingerprint from the container terminal before accepting it. Look for `Authenticated to 192.0.2.10` and press Ctrl-C to close the idle forwarding connection.

Then run `ssh -J dsm-bastion deploy@192.0.2.20`, substituting the destination's own account for `deploy`. The destination should match `PERMIT_OPEN`. Verify its host key separately. For `Permission denied (publickey)`, compare the username and offered fingerprint in `ssh -v -N dsm-bastion` with the active enrollment from step 4.

Before restricting direct access, test an independent recovery path. Check the source address in the destination log, apply the appropriate [firewall policy](appliances.md#published-ports-and-firewalls), and verify both a successful jump and a denied direct login from an untrusted client, including IPv6 where enabled. Recreate the container with its existing volume and verify the host fingerprint persists.
