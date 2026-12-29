FROM node:22-slim

LABEL org.opencontainers.image.source="https://github.com/drfloob/airlock" \
      org.opencontainers.image.description="Sandboxed container image for Antigravity CLI (agy) remote sessions" \
      org.opencontainers.image.licenses="MIT"

# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl wget git openssh-client tzdata \
    ripgrep fd-find jq less vim-tiny procps file \
    unzip xz-utils zip \
    python3 python3-venv python3-pip \
    build-essential \
    && rm -rf /var/lib/apt/lists/*

# agy keeps its login and settings in ~/.gemini, so home is the mounted state folder.
ENV HOME=/config \
    TERM=xterm-256color

# The container runs as your own uid, which may not be node's 1000.
RUN mkdir -p /config /workspace && chmod 1777 /config

COPY lists/sensitive-dirs.txt lists/sensitive-files.txt /usr/local/share/airlock/
COPY docker/entrypoint.sh /usr/local/bin/airlock-entrypoint
RUN chmod 755 /usr/local/bin/airlock-entrypoint

WORKDIR /workspace
USER node
ENTRYPOINT ["/usr/local/bin/airlock-entrypoint"]
