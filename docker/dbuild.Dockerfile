FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Keep the container toolchain aligned with the supported Debian/Ubuntu setup
# script. The repository itself is bind-mounted by dbuild-linux.js at runtime.
COPY scripts/setup/deb.sh /tmp/ffmpeg-setup-deb.sh
RUN bash /tmp/ffmpeg-setup-deb.sh \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs npm ca-certificates \
    && node -e 'if (Number(process.versions.node.split(".")[0]) < 18) process.exit(1)' \
    && rm -rf /var/lib/apt/lists/* /tmp/ffmpeg-setup-deb.sh

WORKDIR /workspace
