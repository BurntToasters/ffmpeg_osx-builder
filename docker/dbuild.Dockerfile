FROM node:26.13.0-bookworm-slim AS node_tools
RUN npm install --global npm@12.2.1 --ignore-scripts

FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Keep the container toolchain aligned with the supported Debian/Ubuntu setup
# script. dbuild-linux.js mounts the recipe and source files read-only.
COPY --from=node_tools /usr/local/bin/node /usr/local/bin/node
COPY --from=node_tools /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
COPY scripts/setup/deb.sh /tmp/ffmpeg-setup-deb.sh
RUN bash /tmp/ffmpeg-setup-deb.sh \
    && ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && node --version && npm --version \
    && rm -rf /var/lib/apt/lists/* /tmp/ffmpeg-setup-deb.sh

WORKDIR /workspace
