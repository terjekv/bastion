FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc

LABEL org.opencontainers.image.source="https://github.com/terjekv/bastion" \
      org.opencontainers.image.description="Forwarding-only OpenSSH bastion with hybrid post-quantum SSH" \
      org.opencontainers.image.licenses="MIT"

RUN apk upgrade --no-cache \
    && apk add --no-cache openssh-server openssh-server-pam openssh-keygen google-authenticator libqrencode \
    && addgroup -S -g 4096 bastion \
    && adduser -S -D -H -h /var/empty -s /sbin/nologin -u 4096 -G bastion bastion \
    && sed -i 's/^bastion:!:/bastion:*:/' /etc/shadow \
    && mkdir -p /etc/bastion/access /var/lib/bastion/host-keys \
    && chmod 0700 /var/lib/bastion/host-keys \
    && mkdir -p /usr/share/bastion \
    && mv /etc/passwd /usr/share/bastion/passwd \
    && cp /usr/share/bastion/passwd /run/bastion-passwd \
    && ln -s /run/bastion-passwd /etc/passwd

COPY LICENSE /usr/share/licenses/bastion/LICENSE
COPY sshd_config /etc/ssh/sshd_config
COPY sshd.pam /etc/pam.d/sshd
COPY --chmod=0755 bastion /usr/local/sbin/bastion
COPY --chmod=0755 bastion-enroll /usr/local/sbin/bastion-enroll
RUN ln -s bastion /usr/local/sbin/bastion-totp

VOLUME /var/lib/bastion/host-keys
EXPOSE 2222
ENTRYPOINT ["/usr/local/sbin/bastion"]
