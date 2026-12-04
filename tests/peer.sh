#!/bin/sh
# Runs only inside the disposable SSH client and destination container.
set -eu
apk add --no-cache openssh-client >/dev/null
install -d -m 0700 /root/.ssh
cd /root/.ssh
for name in user ca certified; do
    ssh-keygen -q -t mldsa44-ed25519 -N '' -f "$name"
done
ssh-keygen -q -t ed25519 -N '' -f classical
ssh-keygen -q -t ed25519 -N '' -f destination_host
cat user.pub classical.pub > authorized_keys
chmod 0600 authorized_keys
ssh-keygen -qs ca -I accepted -n bastion -V -1m:+1h certified.pub
mv certified-cert.pub accepted.pub
ssh-keygen -qs ca -I rejected -n another-user -V -1m:+1h certified.pub
mv certified-cert.pub rejected.pub
ssh-keygen -qs ca -I bob -n bob -V -1m:+1h certified.pub
mv certified-cert.pub bob.pub

# Model a classical-only appliance reached through the hybrid gateway.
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

cat > config <<'CONFIG'
Host alice bob unenrolled mismatch
    BatchMode no
    NumberOfPasswordPrompts 1
    HostName bastion
    Port 2222
Host alice unenrolled
    IdentityFile /root/.ssh/user
Host alice
    User alice
Host bob
    User bob
Host unenrolled
    User unenrolled
Host bob mismatch
    IdentityFile /root/.ssh/certified
    CertificateFile /root/.ssh/bob.pub
Host mismatch
    User alice
Host *
    UserKnownHostsFile /root/.ssh/known_hosts
    StrictHostKeyChecking yes
    IdentitiesOnly yes
    BatchMode yes
    ConnectTimeout 5
Host jump cert wrong classical
    HostName bastion
    Port 2222
    User bastion
Host jump
    IdentityFile /root/.ssh/user
Host cert wrong
    IdentityFile /root/.ssh/certified
Host cert
    CertificateFile /root/.ssh/accepted.pub
Host wrong
    CertificateFile /root/.ssh/rejected.pub
Host classical
    IdentityFile /root/.ssh/classical
Host destination
    HostName peer
    Port 2223
    User target
    IdentityFile /root/.ssh/classical
    ProxyJump jump
CONFIG
