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
    if [ -f "$tmp/totp.yaml" ]; then
        compose_file="$tmp/compose.yaml:$tmp/totp.yaml"
    fi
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
# Legacy shared credentials alone must never start a bastion.
if compose run --rm --no-deps -T --entrypoint timeout bastion 5 /usr/local/sbin/bastion-named >"$tmp/startup" 2>&1; then
    exit 1
fi
grep -F 'enroll at least one named user' "$tmp/startup"
mkdir -p "$tmp/access/users/alice" "$tmp/access/users/bob"
chmod 0755 "$tmp/access/users" "$tmp/access/users/alice" "$tmp/access/users/bob"
cp "$tmp/access/authorized_keys" "$tmp/access/users/alice/authorized_keys"
cp "$tmp/access/trusted_user_ca_keys" "$tmp/access/user_ca.pub"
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
[ "$(client ssh -J bob destination echo certified)" = certified ]
reject 'Permission denied' -J mismatch destination true
reject 'Permission denied' -J wrong-key destination true
start
reject 'Permission denied' -J absent destination true
reject 'Permission denied' -J shared destination true
start
reject 'Permission denied' classical true
reject 'no matching key exchange' -o KexAlgorithms=curve25519-sha256 alice true
reject 'no matching host key type' -o HostKeyAlgorithms=ssh-ed25519 alice true
reject 'open failed' alice true
reject 'administratively prohibited' -W peer:2224 alice
reject 'remote port forwarding failed' -o ExitOnForwardFailure=yes -N -R localhost:4444:peer:2223 alice

# Remove CA trust and recreate with only an explicit reverse listener.
rm "$tmp/access/user_ca.pub"
docker cp "$peer:/root/.ssh/bob_key.pub" "$tmp/access/users/bob/authorized_keys"
chmod 0644 "$tmp/access/users/bob/authorized_keys"
export PERMIT_OPEN=none PERMIT_LISTEN=localhost:4444
start
[ "$(host_key)" = "$key" ]
reject 'Permission denied' bob true
reject 'administratively prohibited' -W peer:2223 alice
client ssh -fN -o ExitOnForwardFailure=yes -R localhost:4444:peer:2223 bob-key
reject 'remote port forwarding failed' -o ExitOnForwardFailure=yes -N -R localhost:4445:peer:2223 alice
mkdir -m 0755 "$tmp/access/users/carol"
if compose exec -T bastion bastion-add-user carol >"$tmp/add-log" 2>&1; then
    echo 'Activated Carol without a public key or CA' >&2
    exit 1
fi
grep -F 'no key or CA for carol' "$tmp/add-log"
if compose exec -T bastion id carol >/dev/null 2>&1; then exit 1; fi
rmdir "$tmp/access/users/carol"
echo 'Passed hybrid SSH, authentication, forwarding policy and persistent host identity.'

cp "$tmp/access/trusted_user_ca_keys" "$tmp/access/user_ca.pub"
cp "$root/compose.totp.yaml" "$tmp/totp.yaml"
compose_file="$compose_file:$tmp/totp.yaml"
export PERMIT_OPEN=peer:2223 PERMIT_LISTEN=none
start
[ "$(host_key)" = "$key" ]
# Bob has an enrolled certificate but has not yet enrolled a phone.
reject 'Permission denied' -J bob destination true
start
reject 'Permission denied' -o PreferredAuthentications=keyboard-interactive -W peer:2223 alice
reject 'Permission denied' -o PreferredAuthentications=publickey -W peer:2223 alice
mv "$tmp/access/users/bob" "$tmp/pending-bob"
start
mv "$tmp/pending-bob" "$tmp/access/users/bob"
compose exec -T bastion bastion-add-user bob
# The phone ceremony and successful certificate login now use a live-added account.
python3 "$root/tests/totp.py" "$(compose ps -q bastion)" "$peer" "$tmp"
start
[ "$(host_key)" = "$key" ]
python3 "$root/tests/totp.py" "$(compose ps -q bastion)" "$peer" "$tmp" --after-recreate
echo 'Passed named 2FA, QR enrollment, cross-user rejection and persistent enrollment.'

# Removing the phone requirement keeps the same accounts, keys and host identity.
compose_file="$tmp/compose.yaml"
start
[ "$(host_key)" = "$key" ]
[ "$(client ssh destination echo jumped)" = jumped ]
[ "$(client ssh -J bob destination echo certified)" = certified ]
reject 'Permission denied' -J shared destination true
reject 'Permission denied' -J wrong-key destination true

# Removing Bob's enrollment revokes his certificate even while its CA stays trusted.
mv "$tmp/access/users/bob" "$tmp/retired-bob"
start
[ "$(client ssh destination echo jumped)" = jumped ]
reject 'Permission denied' -J bob destination true

# Keep an authenticated destination connection open through Alice's bastion login.
client ssh -fMN -S /tmp/active-destination destination
alice_uid=$(compose exec -T bastion id -u alice)
mkdir -m 0755 "$tmp/access/users/bob" "$tmp/access/users/carol" "$tmp/access/users/absent"
docker cp "$peer:/root/.ssh/carol_key.pub" "$tmp/access/users/carol/authorized_keys"
chmod 0644 "$tmp/access/users/carol/authorized_keys"
compose exec -T bastion bastion-add-user carol &
add_pid=$!
compose exec -T bastion bastion-add-user bob
wait "$add_pid"
compose exec -T bastion bastion-add-user carol | grep -Fx 'Already active: carol'
[ "$(compose exec -T bastion id -u carol)" != "$(compose exec -T bastion id -u bob)" ]
[ "$(compose exec -T bastion id -u alice)" = "$alice_uid" ]
if compose exec -T bastion id absent >/dev/null 2>&1; then exit 1; fi
client ssh -S /tmp/active-destination -O check destination
[ "$(client ssh -S /tmp/active-destination -o ProxyCommand=false destination echo retained)" = retained ]
client ssh -S /tmp/active-destination -O exit destination
[ "$(client ssh -J carol destination echo raw)" = raw ]
[ "$(client ssh -J bob destination echo certified)" = certified ]
rmdir "$tmp/access/users/absent"
start
[ "$(client ssh -J carol destination echo persistent)" = persistent ]
echo 'Passed runtime account activation, concurrent adds and uninterrupted forwarding.'
