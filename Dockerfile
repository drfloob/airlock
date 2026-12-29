FROM node:22-slim

# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl wget git openssh-client tzdata \
    ripgrep fd-find jq less vim-tiny procps file \
    unzip xz-utils zip \
    python3 python3-venv python3-pip \
    build-essential \
    && rm -rf /var/lib/apt/lists/*

# Google's installer checks the download's SHA-512. The binary belongs to root, so
# agy cannot replace itself: updates come from "airlock --build".
RUN curl -fsSL https://antigravity.google/cli/install.sh -o /tmp/install.sh \
    && bash /tmp/install.sh --dir /usr/local/bin \
    && rm /tmp/install.sh \
    && chmod 755 /usr/local/bin/agy \
    && agy --version

# agy keeps its login and settings in ~/.gemini, so home is the mounted state folder.
ENV HOME=/config

# The launcher runs as your own uid, which may not be node's 1000.
RUN mkdir -p /config && chmod 1777 /config

USER node
ENTRYPOINT ["agy"]
