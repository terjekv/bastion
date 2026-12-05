FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS alpine-base

FROM alpine-base AS pam-build
RUN apk add --no-cache gcc musl-dev linux-pam-dev
COPY pam_bastion_lock.c /src/pam_bastion_lock.c
RUN cc -std=c11 -D_GNU_SOURCE -Os -Wall -Wextra -Werror -fPIC -shared \
    -Wl,-z,defs,-z,relro,-z,now -o /pam_bastion_lock.so /src/pam_bastion_lock.c -lpam

FROM alpine-base AS runtime-packages
RUN apk upgrade --no-cache \
    && apk add --no-cache openssh-server openssh-server-pam openssh-keygen google-authenticator libqrencode

FROM runtime-packages AS dsm-build
RUN apk add --no-cache alpine-sdk jq
COPY build-dsm-auth /usr/local/bin/
RUN sh /usr/local/bin/build-dsm-auth

FROM dsm-build AS experimental-build
COPY build-experimental-ssh openssh-experimental-key.patch /tmp/
RUN sh /tmp/build-experimental-ssh

FROM runtime-packages AS experimental-test-client
COPY --from=experimental-build /test-client/ssh /usr/local/bin/ssh
COPY --from=experimental-build /compat/ssh-keygen /usr/local/bin/ssh-keygen

FROM runtime-packages

LABEL org.opencontainers.image.source="https://github.com/terjekv/bastion" \
      org.opencontainers.image.description="Forwarding-only OpenSSH bastion with hybrid post-quantum SSH" \
      org.opencontainers.image.licenses="MIT"

RUN addgroup -S -g 4096 bastion \
    && mkdir -p /etc/bastion/access /var/lib/bastion/host-keys \
    && chmod 0700 /var/lib/bastion/host-keys \
    && mkdir -p /usr/share/bastion \
    && mv /etc/passwd /usr/share/bastion/passwd \
    && cp /usr/share/bastion/passwd /run/bastion-passwd \
    && ln -s /run/bastion-passwd /etc/passwd

COPY LICENSE /usr/share/licenses/bastion/LICENSE
COPY sshd_config /etc/ssh/sshd_config
COPY sshd.pam /etc/pam.d/sshd
COPY --from=pam-build /pam_bastion_lock.so /usr/lib/security/pam_bastion_lock.so
COPY --from=dsm-build /out/ /usr/local/libexec/bastion/
COPY --from=experimental-build /compat/ /usr/local/libexec/bastion/compat/
COPY --chmod=0755 bastion /usr/local/sbin/bastion-named
COPY --chmod=0755 bastion-enroll /usr/local/sbin/bastion-enroll
RUN ln -s bastion-named /usr/local/sbin/bastion-totp \
    && ln -s bastion-named /usr/local/sbin/bastion-add-user

VOLUME /var/lib/bastion/host-keys
EXPOSE 2222
ENTRYPOINT ["/usr/local/sbin/bastion-named"]
