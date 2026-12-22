# The container image of the measurement: Ubuntu 24.04 (gcc 13, as round 4
# built ngspice with gcc 13.3), the autotools ngspice's autogen.sh needs, and
# Zig 0.17.1 from PyPI. Built with the Modal tool's `modal-image-build`.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends build-essential autoconf automake libtool \
    bison flex git xz-utils curl ca-certificates util-linux procps python3 python3-pip \
    && rm -rf /var/lib/apt/lists/*
RUN pip3 install --break-system-packages ziglang==0.17.1
