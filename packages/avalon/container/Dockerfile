# ROCm 10.2 to compile and run the engine: Arch Linux as it was on 25 December
# 2026. The base image is pinned by digest and every package by checksum, so
# building this again later gives the same files.
FROM docker.io/library/archlinux@sha256:754e5935939a70ad97ee24578ecab61bd0d04575d9d6ad0a4063bda57c825d36
COPY packages.sha256 /
RUN set -eu; mkdir /packages; cd /packages; \
    awk '{ print "url=https://archive.archlinux.org/repos/2026/12/25/" $2 "\noutput=" $2 }' /packages.sha256 \
      | curl --fail --silent --show-error --location --retry 5 --create-dirs --parallel --parallel-max 4 --config -; \
    sha256sum --check --quiet /packages.sha256; \
    pacman --upgrade --noconfirm */os/x86_64/*; \
    rm -r /packages
