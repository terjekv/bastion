# Require a personal code at bastion login

Every bastion user needs a [named enrollment](operations.md#named-enrollment). Adding `compose.totp.yaml` requires each person to present both their enrolled hybrid key or certificate and a six-digit time-based one-time password (TOTP) for every new bastion SSH connection. Existing SSH connections can carry additional forwards, including connections reused through SSH multiplexing. The appliance still authenticates the destination login.

## Prepare the bastion

1. Prepare the image, enroll your users' keys or certificates and set your forwarding allowlist using the [quick start](../README.md#quick-start). For an existing named key-only deployment, keep the same enrollment directories, project name and host-key volume. Keep a tested management-console recovery path.
2. Add the line below to the project's `.env` to select both Compose files on Linux or macOS.

   ```dotenv
   COMPOSE_FILE=docker-compose.yml:compose.totp.yaml
   ```

3. Run `docker compose config` and check the entrypoint is `/usr/local/sbin/bastion-totp`. Start the bastion with `docker compose up -d`. Alice can sign in after she enrolls her phone.

## Enroll a phone

At a private Docker terminal with Alice present, start enrollment from the administrator's trusted console.

```sh
docker compose exec bastion bastion-enroll alice
```

Alice scans the terminal QR code with Google Authenticator or another TOTP app, then enters the current code at the confirmation prompt. Use the manual setup key if scanning is inconvenient. The QR is generated locally. Treat both the QR and the manual key as a reusable credential. Keep them out of tickets, terminal recordings and chat. The helper refuses to replace an existing enrollment. Enrollment is deliberately separate from SSH login so possession of a stolen key cannot register a new phone. [Google Authenticator PAM module](https://github.com/google/google-authenticator-libpam)

On Alice's workstation, use the [bastion and destination SSH configuration](appliances.md#same-host-appliance). Set `User alice` and her `IdentityFile` in the **bastion** stanza. If the client restricts authentication methods, allow `PreferredAuthentications publickey,keyboard-interactive` there. Pin both host keys. Open `ssh legacy-nas` from an interactive terminal. Enter Alice's code when the bastion prompts, then authenticate to the appliance with its own credentials. Wait for a fresh code before opening another bastion connection. Check that both the host and phone have accurate clocks.

Only one verification can be in progress for Alice at a time. If she opens a second connection while the first prompt is pending, the bastion refuses the second attempt. Finish or cancel the first prompt, then retry. Other accounts can authenticate independently.

## Recovery and removal

The root-only `totp` volume stores each person's seed, used-code state, attempt counters and lock file. Keep the lock files in place and use the enrollment helper for recovery. If bastion instances share a TOTP volume, the storage must enforce `flock` across all instances. Enrollment configures three attempts per 30 seconds and a three-step clock window. Back up this volume as a secret alongside the private host-key volume. Preserve both during recreation and rollback. Removing volumes with `docker compose down -v` loses both identities and enrollments.

- **Lost phone.** Verify the person through your independent recovery channel. From the trusted console, run `docker compose exec bastion bastion-enroll --remove alice`. This waits for any verification in progress before removing the seed. Restart the service to disconnect established clients. Run the enrollment command again with the verified user. A missing seed denies login.
- **Remove a person.** Move their directory out of `access/users/`, remove their seed as above and restart the service to reload accounts and end existing connections. Delete their old seed before reissuing the same username.
- **Disable the phone requirement.** Remove `COMPOSE_FILE` from `.env` and run `docker compose up -d` under the same project name. Verify the bastion fingerprint and log in with the same named account and key or certificate. Retain or retire the private TOTP volume according to your recovery policy.
