# Require a personal code at gateway login

The administrator selects one authentication policy for the entire deployment. The standard Compose file uses hybrid public-key authentication for the shared `bastion` account. Adding `compose.totp.yaml` requires a named hybrid key or certificate **and** a six-digit time-based one-time password (TOTP) for every new gateway SSH connection. Existing SSH connections can carry additional forwards, including connections reused through SSH multiplexing. Destination accounts, passwords and SSH algorithms remain under the appliance's control.

## Prepare the gateway

1. Use deployment files and an image with 2FA support. The v2.0.1 image supports key-only access. To use this checkout before a compatible release is published, run `docker build -t bastion:local .` and set `BASTION_IMAGE=bastion:local` in `.env`. The overlay selects a dedicated entrypoint so an older image fails to start.
2. Add the line below to the project's `.env` to select both Compose files on Linux or macOS. Keep the project name and existing host-key volume when switching modes. Set `BIND_ADDRESS` and `PERMIT_OPEN` as in the [appliance guide](appliances.md). Keep a tested management-console recovery path.

   ```dotenv
   COMPOSE_FILE=docker-compose.yml:compose.totp.yaml
   ```

3. Create one directory per user on the Docker host. For example, copy Alice's **public** hybrid key from her workstation and install it below. Use a separate key for each person. Names start with a lowercase letter, contain only lowercase letters, digits, underscores or hyphens, and have at most 32 characters. System names, including `root` and `bastion`, are reserved.

   ```sh
   mkdir -p access/users/alice
   install -m 0644 alice.pub access/users/alice/authorized_keys
   ```

   For certificates, install the trusted hybrid CA public key as `access/user_ca.pub`, create Alice's directory, and issue a hybrid user certificate with the principal `alice`. Leave her `authorized_keys` absent if she must use a certificate. Provision at least one user. The shared account and its top-level access files are ignored in 2FA mode. When migrating, retire any shared access files from the mounted directory so starting a key-only image cannot reopen the old login path.

4. Run `docker compose config` and check the entrypoint is `/usr/local/sbin/bastion-totp`. Start the gateway with `docker compose up -d`. Until Alice has an enrolled phone, her key alone cannot open a forward.

## Enroll a phone

At a private Docker terminal with Alice present, start enrollment from the administrator's trusted console.

```sh
docker compose exec bastion bastion-enroll alice
```

Alice scans the terminal QR code with Google Authenticator or another TOTP app, then enters the current code at the confirmation prompt. Use the manual setup key if scanning is inconvenient. The QR is generated locally. Treat both the QR and the manual key as a reusable credential. Keep them out of tickets, terminal recordings and chat. The helper refuses to replace an existing enrollment. Enrollment is deliberately separate from SSH login so possession of a stolen key cannot register a new phone. [Google Authenticator PAM module](https://github.com/google/google-authenticator-libpam)

On Alice's workstation, use the [gateway and destination SSH configuration](appliances.md#same-host-appliance). Set `User alice` and her `IdentityFile` in the **gateway** stanza. If the client restricts authentication methods, allow `PreferredAuthentications publickey,keyboard-interactive` there. Pin both host keys. Open `ssh legacy-nas` from an interactive terminal. Enter Alice's code when the gateway prompts, then authenticate to the appliance with its own credentials. With the same already-used code a second fresh gateway connection will be refused. Wait for a new code. Check that both the host and phone have accurate clocks.

## Recovery and removal

The root-only `totp` volume stores each person's seed, used-code state and attempt counters. Enrollment configures three attempts per 30 seconds and a three-step clock window. Back up this volume as a secret alongside the private host-key volume. Preserve both during recreation and rollback. Removing volumes with `docker compose down -v` loses both identities and enrollments.

- **Lost phone.** Verify the person through your independent recovery channel. From the trusted console, remove only the affected enrollment (for example, `docker compose exec bastion rm /var/lib/bastion/totp/alice`). Restart the service to disconnect established clients. Run the enrollment command again with the verified user. A missing seed denies login.
- **Remove a person.** Move their directory out of `access/users/`, remove their seed as above and restart the service to reload accounts and end existing connections. Delete their old seed before reissuing the same username.
- **Opt out for the deployment.** Prepare the shared key or CA from the [key-only quick start](../README.md#quick-start-with-the-published-image). Remove `COMPOSE_FILE` from `.env` and run `docker compose up -d` under the same project name. Verify the gateway fingerprint and the intended key-only login. Retain or retire the private TOTP volume according to your recovery policy.
