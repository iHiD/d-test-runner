FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

ARG DMD_VERSION=2.113.1

# The RUN below builds the runner's tools with tools/build.sh, which uses DMD's
# own frontend from the release's source, before it deletes the source.
COPY tools /opt/test-runner/tools

# install.sh verifies every download against the D keyring with gpg,
# but silently skips verification if gpg is missing, so gpg is required here.
#
# dmd only uses gcc as a linker driver, so skip the C compiler proper
# (cc1), the LTO compiler and the sanitizer runtimes.
# bin/build-program.sh links the traced copy of a program with gold
# (binutils-gold), which links it about twice as fast as the default linker.
RUN printf '%s\n' \
        'path-exclude=/usr/libexec/gcc/*/cc1' \
        'path-exclude=/usr/libexec/gcc/*/lto1' \
        'path-exclude=/usr/lib/x86_64-linux-gnu/lib*san.so*' \
        'path-exclude=/usr/lib/gcc/*/lib*san*' \
        > /etc/dpkg/dpkg.cfg.d/exclude-unused-gcc && \
    apt-get update && \
    apt-get install --yes --no-install-recommends \
        binutils-gold ca-certificates curl gcc gpg jq libc6-dev xz-utils && \
    curl -fsSL https://dlang.org/install.sh -o /tmp/install.sh && \
    bash /tmp/install.sh -p /opt/dlang install "dmd-${DMD_VERSION}" && \
    rm /tmp/install.sh && \
    printf '#!/bin/sh\nexec /opt/dlang/dmd-%s/linux/bin64/dmd "$@"\n' "${DMD_VERSION}" > /usr/bin/dmd && \
    chmod +x /usr/bin/dmd && \
    mv "/opt/dlang/dmd-${DMD_VERSION}/linux/bin64/dub" /usr/bin/dub && \
    /opt/test-runner/tools/build.sh "/opt/dlang/dmd-${DMD_VERSION}/src" && \
    cd "/opt/dlang/dmd-${DMD_VERSION}" && \
    rm -rf html man src/dmd linux/bin32 linux/lib32 && \
    cd / && \
    apt-get purge --yes --auto-remove ca-certificates curl gpg xz-utils && \
    rm -rf /root/.gnupg && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt/test-runner
COPY . .
# bin/build-program.sh links every program with program/worlds_errors.d.
# Compiling it once here saves compiling it in each build.
RUN dmd -c -g -of=tools/bin/worlds_errors.o program/worlds_errors.d
ENTRYPOINT ["/opt/test-runner/bin/run.sh"]
