#!/bin/sh
# Runs only inside the disposable SSH client and destination container.
set -eu
apk add --no-cache openssh-client >/dev/null
install -d -m 0700 /root/.ssh
cd /root/.ssh
for name in user ca certified host; do
    ssh-keygen -q -t mldsa44-ed25519 -N '' -f "$name"
done
ssh-keygen -q -t ed25519 -N '' -f classical
cat user.pub classical.pub > authorized_keys
chmod 0600 authorized_keys
ssh-keygen -qs ca -I accepted -n bastion -V -1m:+1h certified.pub
mv certified-cert.pub accepted.pub
ssh-keygen -qs ca -I rejected -n another-user -V -1m:+1h certified.pub
mv certified-cert.pub rejected.pub

# The destination is a separate SSH server with a real session channel.
adduser -D target
passwd -d target >/dev/null
install -m 0644 user.pub /etc/ssh/peer_authorized_keys
/usr/sbin/sshd -f /dev/null -p 2223 -h /root/.ssh/host \
    -o AllowUsers=target -o AuthenticationMethods=publickey \
    -o AuthorizedKeysFile=/etc/ssh/peer_authorized_keys
printf '[peer]:2223 %s\n' "$(cat host.pub)" > known_hosts

cat > config <<'CONFIG'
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
Host jump destination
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
    ProxyJump jump
CONFIG
