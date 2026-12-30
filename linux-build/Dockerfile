# Build smbd in a Linux container instead of the NetBSD 10 VMs, with the same
# build scripts, and compare it with the smbd in dist/. In the repo's root:
#
#   docker build -f linux-build/Dockerfile --output out/linux .
#
# README.md explains each fix that Linux needs. This needs BuildKit, which is
# Docker's default builder.

FROM ubuntu:24.04 AS packages
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gcc-9 g++-9 libc6-dev zlib1g-dev make m4 file bison flex libparse-yapp-perl git pkgconf \
        python3 gawk curl ca-certificates xz-utils bzip2 patch \
    && rm -rf /var/lib/apt/lists/*
# The build scripts call the host compiler by pkgsrc's path; the libraries'
# configure scripts look for cc.
RUN mkdir -p /usr/pkg/gcc7/bin \
    && ln -s /usr/bin/gcc-9 /usr/pkg/gcc7/bin/gcc \
    && ln -s /usr/bin/g++-9 /usr/pkg/gcc7/bin/g++ \
    && ln -s gcc-9 /usr/bin/cc
# smbd contains the paths of its source files, so BUILD must be the VM's.
ENV PROJECT=/project BUILD=/root/airport-samba4-build
RUN mkdir -p "$BUILD/logs"
WORKDIR /project
COPY SOURCES ./
COPY scripts/lib/step.sh scripts/lib/
COPY scripts/fetch-sources.sh scripts/samba-common.sh scripts/

# NetBSD 7.2's cross toolchain, headers and libraries. The sources are
# unpacked first, to fix their config.guess files. Each step removes what the
# later ones do not need: archives, sources and object files.
FROM packages AS toolchain
COPY scripts/build-toolchain.sh scripts/
COPY linux-build/newer-config-guess.sh linux-build/
RUN bash scripts/fetch-sources.sh netbsd-7.2/src.tgz netbsd-7.2/gnusrc.tgz \
        netbsd-7.2/sharesrc.tgz netbsd-7.2/syssrc.tgz \
    && for set in src gnusrc sharesrc syssrc; do \
           tar -xzf "downloads/netbsd-7.2/$set.tgz" -C "$BUILD" || exit 1; \
       done \
    && bash linux-build/newer-config-guess.sh "$BUILD/usr/src" \
    && . scripts/lib/step.sh && step toolchain build-toolchain.sh \
    && rm -rf downloads "$BUILD/usr" "$BUILD/obj"

# GMP, nettle, libtasn1 and GnuTLS.
FROM toolchain AS libraries
COPY patches patches
COPY scripts/build-libraries.sh scripts/
RUN . scripts/lib/step.sh && step libraries build-libraries.sh \
    && rm -rf downloads "$BUILD/src"

# Samba: its build-time tools compile through samba-host-gcc, and its
# configure sees NetBSD 6 (platform/).
FROM libraries AS samba
COPY scripts/lib/data-segment-check.sh scripts/lib/
COPY scripts/build-samba.sh scripts/test-smbd.sh scripts/
COPY linux-build/samba-host-gcc linux-build/linux-host.h linux-build/
COPY linux-build/platform linux-build/platform
RUN chmod +x linux-build/samba-host-gcc \
    && ln -sf /project/linux-build/samba-host-gcc /usr/pkg/gcc7/bin/gcc \
    && . scripts/lib/step.sh \
    && (export PYTHONPATH=/project/linux-build/platform; step samba build-samba.sh) \
    && bash scripts/test-smbd.sh "$BUILD/samba-stage/smbd.stripped"

# What the build brings back. A difference from dist/ is a result to look at,
# so it does not fail the build.
FROM samba AS compare
# The unit tests: tools/ffs_read.py, with NetBSD's nbmakefs from the toolchain.
COPY tools tools
COPY tests/test_ffs_read.py tests/
RUN python3 -m unittest discover -s tests
COPY linux-build/compare.sh linux-build/
COPY dist dist
RUN mkdir /result && cp -R "$BUILD/logs" /result/ \
    && cp "$BUILD/samba-stage/smbd.stripped" /result/smbd \
    && cp "$BUILD/samba-work/smbd.map" /result/logs/ \
    && cp "$BUILD/src/samba/bin/config.log" /result/logs/samba-config.log \
    && for reference in dist/smbd-*; do \
           bash linux-build/compare.sh /result/smbd "$reference" || true; \
       done | tee /result/comparison.txt

FROM scratch
COPY --from=compare /result /
