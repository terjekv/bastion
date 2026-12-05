# Maintaining and releasing Bastion

The hardened series starts at **v2.0.0**. Use a patch version for compatible fixes and security rebuilds, a minor version for compatible features, and a major version for breaking changes to authentication, forwarding, or deployment. Record user-visible changes and upgrade steps in the [changelog](../CHANGELOG.md) before pushing the release commit. [Semantic Versioning](https://semver.org/)

1. Select a successful `Bastion image` run on `main`. Copy the source commit, build tag and full multi-platform digest from its summary. A scheduled rebuild can have a new digest at the same commit.
2. Prepare release notes from the changelog entry. End the notes with these two plain-text lines, substituting the values from the selected run. Save the notes to a temporary file.

   ```text
   Candidate: build-<run-id>-<attempt>
   Image: ghcr.io/terjekv/bastion@sha256:<index-digest>
   ```

3. Publish a stable GitHub Release with an unused tag at the selected commit. For example, run `gh release create v2.0.0 --target <full-commit-sha> --title v2.0.0 --notes-file <notes-file> --latest`. Use `--latest=false` for a backport.
4. Check the **Promote stable release** workflow. It verifies the named CI run and digest, then tags that exact image index with the version (for example, `:2.0.0`). It also moves `:latest` when GitHub marks this release as latest. Promotion preserves both architectures and their attestations. Keep published version tags fixed and issue a new patch version for a correction.

## Run the integration tests

Use a Linux container engine, Compose and Python 3 on the test workstation. Build the image and run the suite from the repository root.

```sh
docker build -t bastion:local .
sh tests/smoke.sh bastion:local
sh tests/smoke.sh bastion:local --dsm
```

The suite creates a disposable Compose project with a classical-only SSH destination. It checks named key and certificate enrollment, shared-login rejection, both handshakes, forward allowlists, rejection of shell access, CA removal and host identity across recreation. It drives interactive phone enrollment and recovery, checks mismatched credentials and replay rejection, and switches back to the same named key-only accounts. During a live verification prompt it checks that the account lock is held and a different user can sign in.

CI also compares the daemon's complete key exchange, host key, user key and CA signature allowlists with the expected values in each sandbox, key policy and authentication mode. It checks the global configuration and both enrolled test users. To inspect one deployment, run `docker compose run --rm --no-deps -T bastion -T`. Append `-C user=alice,host=peer,addr=192.0.2.1` to evaluate connection-specific settings.

The `--dsm` run makes the test container return the DSM kernel's error when OpenSSH attempts to install a seccomp filter. It verifies that the default configuration refuses the connection, then repeats the suite with the resource-limit sandbox.

To exercise the experimental identifier on Linux, build the test-only SSH client and run the suite with both formats enabled. The suite checks strict-mode rejection before enablement, successful forwarding with each key format, TOTP, host-key persistence, and rejection after opt-out.

```sh
docker build --target experimental-test-client -t bastion:experimental-test-client .
BASTION_EXPERIMENTAL_KEYS=yes BASTION_TEST_PEER_IMAGE=bastion:experimental-test-client sh tests/smoke.sh bastion:local
BASTION_EXPERIMENTAL_KEYS=yes BASTION_TEST_PEER_IMAGE=bastion:experimental-test-client sh tests/smoke.sh bastion:local --dsm
```

To deploy a local build with Compose, set `BASTION_IMAGE=bastion:local` in `.env` and run `docker compose up -d --pull never`. When publishing a new stable version, update the version and index digest in [.env.example](../.env.example) once promotion completes.
