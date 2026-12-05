#!/bin/sh
# Runs only inside the disposable SSH client and destination container.
set -eu
apk add --no-cache openssh-client >/dev/null
install -d -m 0700 /root/.ssh
cd /root/.ssh
for name in alice_key bob_key carol_key ca certified; do
    ssh-keygen -q -t mldsa44-ed25519 -N '' -f "$name"
done
ssh-keygen -q -t ed25519 -N '' -f classical
ssh-keygen -q -t ed25519 -N '' -f destination_host
cat alice_key.pub classical.pub > authorized_keys
chmod 0600 authorized_keys
ssh-keygen -qs ca -I absent -n absent -V -1m:+1h certified.pub
mv certified-cert.pub absent.pub
ssh-keygen -qs ca -I bob -n bob -V -1m:+1h certified.pub
mv certified-cert.pub bob.pub

# Model a classical-only appliance reached through the hybrid bastion.
adduser -D target
passwd -d target >/dev/null
install -m 0644 classical.pub /etc/ssh/peer_authorized_keys
/usr/sbin/sshd -f /dev/null -p 2223 -h /root/.ssh/destination_host -o KexAlgorithms=curve25519-sha256 \
    -o AllowUsers=target -o AuthenticationMethods=publickey \
    -o AuthorizedKeysFile=/etc/ssh/peer_authorized_keys
printf '[peer]:2223 %s\n' "$(cat destination_host.pub)" > known_hosts

# OpenSSH invokes this program only in the disposable test client.
cat > /tmp/askpass <<'ASKPASS'
#!/bin/sh
echo "${TEST_CODE:-invalid}"
ASKPASS
chmod 0700 /tmp/askpass

if [ "${BASTION_EXPERIMENTAL_KEYS:-no}" = yes ]; then
    ssh-keygen -q -t ssh-mldsa44-ed25519@openssh.com -N '' -f experimental_key
    cat experimental_key.pub >> authorized_keys
    cat > config <<'EXPERIMENTAL'
Host experimental
    HostName bastion
    Port 2222
    User alice
    IdentityFile /root/.ssh/experimental_key
    HostKeyAlgorithms ssh-mldsa44-ed25519@openssh.com
    PubkeyAcceptedAlgorithms ssh-mldsa44-ed25519@openssh.com
    BatchMode no
    NumberOfPasswordPrompts 1
EXPERIMENTAL
fi
cat >> config <<'CONFIG'
Host alice bob bob-key carol mismatch wrong-key shared absent classical
    BatchMode no
    NumberOfPasswordPrompts 1
    HostName bastion
    Port 2222
Host alice wrong-key shared
    IdentityFile /root/.ssh/alice_key
Host alice mismatch classical
    User alice
Host bob bob-key wrong-key
    User bob
Host bob-key
    IdentityFile /root/.ssh/bob_key
Host carol
    User carol
    IdentityFile /root/.ssh/carol_key
Host bob mismatch absent
    IdentityFile /root/.ssh/certified
Host bob mismatch
    CertificateFile /root/.ssh/bob.pub
Host shared
    User bastion
Host absent
    User absent
    CertificateFile /root/.ssh/absent.pub
Host *
    UserKnownHostsFile /root/.ssh/known_hosts
    StrictHostKeyChecking yes
    IdentitiesOnly yes
    BatchMode yes
    ConnectTimeout 5
Host classical
    IdentityFile /root/.ssh/classical
Host destination
    HostName peer
    Port 2223
    User target
    IdentityFile /root/.ssh/classical
    ProxyJump alice
CONFIG
