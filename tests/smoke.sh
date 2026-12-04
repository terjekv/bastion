#!/bin/sh
# Exercise the release image under the same runtime restrictions as Compose.
set -eu
export BASTION_IMAGE="${1:?usage: sh tests/smoke.sh IMAGE}"
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
project=bastion-test-$(basename "$tmp" | tr '[:upper:].' '[:lower:]-')
peer=$project-peer
export BIND_ADDRESS=127.0.0.1 BIND_PORT=0 PERMIT_OPEN=peer:2223 PERMIT_LISTEN=none
mkdir "$tmp/access"
cp "$root/docker-compose.yml" "$tmp/compose.yaml"
compose_file="$tmp/compose.yaml"
compose() { COMPOSE_FILE="$compose_file" docker compose -p "$project" "$@"; }
client() { docker exec "$peer" "$@"; }
cleanup() {
    status=$?
    if [ "$status" != 0 ]; then
        [ ! -f "$tmp/negotiated" ] || tail -30 "$tmp/negotiated" >&2
        compose logs >&2 || true
    fi
    docker rm -fv "$peer" >/dev/null 2>&1 || true
    compose down -v >/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT
compose create --pull never
docker run -d --name "$peer" --network "${project}_default" --network-alias peer \
    --entrypoint sleep "$BASTION_IMAGE" 600 >/dev/null
docker exec -i "$peer" sh -se < "$root/tests/peer.sh"
docker cp "$peer:/root/.ssh/authorized_keys" "$tmp/access/authorized_keys"
docker cp "$peer:/root/.ssh/ca.pub" "$tmp/access/trusted_user_ca_keys"
chmod 0755 "$tmp/access"
chmod 0644 "$tmp/access/authorized_keys" "$tmp/access/trusted_user_ca_keys"
start() {
    compose up -d --pull never --force-recreate
    retries=0
    until client nc -z -w 1 bastion 2222; do
        retries=$((retries + 1))
        [ "$retries" -lt 15 ] || return 1
        sleep 1
    done
}
host_key() {
    compose exec -T bastion ssh-keygen -y -f /var/lib/bastion/host-keys/ssh_host_mldsa44_ed25519_key
}
reject() {
    diagnostic=$1
    shift
    if client timeout 8 ssh "$@" >"$tmp/log" 2>&1; then
        echo "Unexpected SSH success: $*" >&2
        return 1
    fi
    grep -F "$diagnostic" "$tmp/log" >/dev/null || { cat "$tmp/log" >&2; return 1; }
}
start
key=$(host_key)
printf '[bastion]:2222 %s\n' "$key" | docker exec -i "$peer" sh -c 'cat >> /root/.ssh/known_hosts'
[ "$(client ssh -v destination echo jumped 2>"$tmp/negotiated")" = jumped ]
grep -F 'kex: algorithm: mlkem768x25519-sha256' "$tmp/negotiated" >/dev/null
grep -F 'kex: host key algorithm: ssh-mldsa44-ed25519' "$tmp/negotiated" >/dev/null
grep -F 'kex: algorithm: curve25519-sha256' "$tmp/negotiated" >/dev/null
grep -F 'kex: host key algorithm: ssh-ed25519' "$tmp/negotiated" >/dev/null
[ "$(client ssh -J cert destination echo certified)" = certified ]
reject 'Permission denied' -J wrong destination true
reject 'Permission denied' classical true
reject 'no matching key exchange' -o KexAlgorithms=curve25519-sha256 jump true
reject 'no matching host key type' -o HostKeyAlgorithms=ssh-ed25519 jump true
reject 'open failed' jump true
reject 'administratively prohibited' -W peer:2224 jump
reject 'remote port forwarding failed' -o ExitOnForwardFailure=yes -N -R localhost:4444:peer:2223 jump

# Remove CA trust and recreate with only an explicit reverse listener.
rm "$tmp/access/trusted_user_ca_keys"
export PERMIT_OPEN=none PERMIT_LISTEN=localhost:4444
start
[ "$(host_key)" = "$key" ]
reject 'Permission denied' cert true
reject 'administratively prohibited' -W peer:2223 jump
client ssh -fN -o ExitOnForwardFailure=yes -R localhost:4444:peer:2223 jump
reject 'remote port forwarding failed' -o ExitOnForwardFailure=yes -N -R localhost:4445:peer:2223 jump
echo 'Passed hybrid SSH, authentication, forwarding policy and persistent host identity.'

mkdir -p "$tmp/access/users/alice" "$tmp/access/users/bob" "$tmp/access/users/unenrolled"
docker cp "$peer:/root/.ssh/user.pub" "$tmp/access/users/alice/authorized_keys"
cp "$tmp/access/users/alice/authorized_keys" "$tmp/access/users/unenrolled/authorized_keys"
docker cp "$peer:/root/.ssh/ca.pub" "$tmp/access/user_ca.pub"
cp "$root/compose.totp.yaml" "$tmp/totp.yaml"
compose_file="$compose_file:$tmp/totp.yaml"
export PERMIT_OPEN=peer:2223 PERMIT_LISTEN=none
start
[ "$(host_key)" = "$key" ]
# The shared access files from the default deployment are still mounted.
reject 'Permission denied' -J jump destination true
reject 'Permission denied' -J cert destination true
# The negative cases all originate from one peer. Reset OpenSSH's per-source
# penalties between groups so subsequent checks actually reach authentication.
start
reject 'Permission denied' -J mismatch destination true
reject 'Permission denied' -J unenrolled destination true
start
reject 'Permission denied' -o PreferredAuthentications=keyboard-interactive -W peer:2223 alice
reject 'Permission denied' -o PreferredAuthentications=publickey -W peer:2223 alice
start
python3 "$root/tests/totp.py" "$(compose ps -q bastion)" "$peer" "$tmp"
start
[ "$(host_key)" = "$key" ]
python3 "$root/tests/totp.py" "$(compose ps -q bastion)" "$peer" "$tmp" --after-recreate
echo 'Passed named 2FA, QR enrollment, cross-user rejection and persistent enrollment.'

# Opt out using the same project and verify the original key-only policy and identity.
with_totp=$compose_file
compose_file="$tmp/compose.yaml"
start
[ "$(host_key)" = "$key" ]
[ "$(client ssh destination echo jumped)" = jumped ]
reject 'Permission denied' -J alice destination true
compose_file=$with_totp
