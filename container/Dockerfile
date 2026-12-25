# The seat image (SEAT-090, GAL-D53). One image serves every coding seat. It
# holds both agent CLIs at pinned versions, the git guard and the egress proxy.
#
# Build it with scripts/seat-container.ps1 -Action Build, which prints the
# digest that dispatch needs. A project that needs a toolchain builds its own
# image FROM the name given to that build (Docker cannot build FROM the digest of an
# image that was never pushed) and passes the new image's digest. It must end with
# USER 1000:1000 and leave /opt/gal and /usr/local/bin/git as they are.
#
# To move a pin: change the version and its checksum together, rebuild, and run
# scripts/seat-live-check.ps1 in the kit against the new digest.
FROM node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e

ARG CODEX_VERSION=0.180.0
ARG AGY_VERSION=1.6.4
ARG AGY_URL=https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.4-4620199824064512/linux-x64/cli_linux_x64.tar.gz
ARG AGY_SHA512=ec5844c3130cd78b9ccdb10ec9bf6f6ec960933b4cc3efe7c23c6a80b4635591d2a4b3cc9d8e25c5afe0b60adddca3452cbea67112bade42f09240ad5e1d3272
ARG PWSH_VERSION=7.4.6
ARG PWSH_SHA256=6f6015203c47806c5cc444c19d8ed019695e610fbd948154264bf9ca8e157561

LABEL gal.image=seat gal.codex=${CODEX_VERSION} gal.antigravity=${AGY_VERSION}

RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates curl ripgrep python3 libicu72 \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/pwsh.tgz "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-x64.tar.gz" \
 && echo "${PWSH_SHA256}  /tmp/pwsh.tgz" | sha256sum -c - \
 && mkdir -p /opt/pwsh && tar xzf /tmp/pwsh.tgz -C /opt/pwsh && chmod 755 /opt/pwsh/pwsh \
 && ln -s /opt/pwsh/pwsh /usr/local/bin/pwsh && rm /tmp/pwsh.tgz

RUN npm install -g "@openai/codex@${CODEX_VERSION}" && npm cache clean --force \
 && codex --version | grep -F "${CODEX_VERSION}"

RUN curl -fsSL -o /tmp/agy.tgz "${AGY_URL}" \
 && echo "${AGY_SHA512}  /tmp/agy.tgz" | sha512sum -c - \
 && tar xzf /tmp/agy.tgz -C /tmp antigravity && install -m 755 /tmp/antigravity /usr/local/bin/agy \
 && rm /tmp/agy.tgz /tmp/antigravity \
 && HOME=/tmp/agy-home agy --version | grep -F "${AGY_VERSION}" && rm -rf /tmp/agy-home

# Self-update is off for both CLIs. The read-only root is the layer that holds.
ENV AGY_CLI_DISABLE_AUTO_UPDATE=true NPM_CONFIG_UPDATE_NOTIFIER=false POWERSHELL_TELEMETRY_OPTOUT=1 POWERSHELL_UPDATECHECK=Off
RUN mkdir -p /etc/codex && printf 'check_for_update_on_startup = false\n' > /etc/codex/config.toml

# A Windows checkout can hand these files over with CRLF endings, which sh
# would refuse, so the endings are normalized here.
COPY git-guard.sh proxy.js /opt/gal/
RUN sed -i 's/\r$//' /opt/gal/git-guard.sh /opt/gal/proxy.js \
 && chmod 755 /opt/gal/git-guard.sh && ln -s /opt/gal/git-guard.sh /usr/local/bin/git \
 && /usr/bin/git config --system --add safe.directory '*' \
 && mkdir -p /work /seat /src && chown 1000:1000 /work /seat

USER 1000:1000
WORKDIR /work
