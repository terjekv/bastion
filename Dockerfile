FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc

LABEL org.opencontainers.image.source="https://github.com/terjekv/bastion" \
      org.opencontainers.image.description="Forwarding-only OpenSSH bastion with hybrid post-quantum SSH" \
      org.opencontainers.image.licenses="MIT"

RUN apk upgrade --no-cache \
    && apk add --no-cache openssh-server openssh-keygen \
    && addgroup -S -g 4096 bastion \
    && adduser -S -D -H -h /var/empty -s /sbin/nologin -u 4096 -G bastion bastion \
    && sed -i 's/^bastion:!:/bastion:*:/' /etc/shadow \
    && mkdir -p /etc/bastion/access /var/lib/bastion/host-keys \
    && chmod 0700 /var/lib/bastion/host-keys

COPY LICENSE /usr/share/licenses/bastion/LICENSE
COPY sshd_config /etc/ssh/sshd_config
COPY --chmod=0755 bastion /usr/local/sbin/bastion

VOLUME /var/lib/bastion/host-keys
EXPOSE 2222
ENTRYPOINT ["/usr/local/sbin/bastion"]
