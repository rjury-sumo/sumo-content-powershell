# PowerShell is installed from the official, pinned and checksum-verified GitHub release tarball
# rather than mcr.microsoft.com/powershell, whose images are amd64-only and lag behind patch releases.
#
# To update PowerShell: change PWSH_VERSION and both SHA256 values (from the GitHub release asset digests
# or hashes.sha256 at https://github.com/PowerShell/PowerShell/releases).
#
# Builds natively for linux/amd64 and linux/arm64, e.g.
#   docker build -t sumo-content-powershell .
#   docker buildx build --platform linux/amd64,linux/arm64 -t sumo-content-powershell .

ARG UBUNTU_IMAGE=ubuntu:24.04
ARG PWSH_VERSION=7.6.11

################################################################
# fetch + verify PowerShell (no network access needed inside the build container)
FROM ${UBUNTU_IMAGE} AS pwsh
ARG PWSH_VERSION
ARG TARGETARCH
ADD --checksum=sha256:8c0150127a24e1d2058b725d205fde9c64217934f9ff7bb1b5e14ccc68a2d798 \
    https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-x64.tar.gz /tmp/pwsh-amd64.tar.gz
ADD --checksum=sha256:92e565d57588b625d3f086b94101bc5b1250cc22d07f50b02b1f7313fee7ebb0 \
    https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-arm64.tar.gz /tmp/pwsh-arm64.tar.gz
RUN mkdir -p /opt/microsoft/powershell/7 \
    && tar -xzf "/tmp/pwsh-${TARGETARCH:-amd64}.tar.gz" -C /opt/microsoft/powershell/7 \
    && chmod +x /opt/microsoft/powershell/7/pwsh

################################################################
FROM ${UBUNTU_IMAGE}

# PowerShell runtime dependencies (https://learn.microsoft.com/powershell/scripting/install/install-ubuntu)
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates less libgssapi-krb5-2 libicu74 libssl3t64 tzdata zlib1g \
    && apt-get upgrade -y \
    && rm -rf /var/lib/apt/lists/*

COPY --from=pwsh /opt/microsoft/powershell /opt/microsoft/powershell
RUN ln -s /opt/microsoft/powershell/7/pwsh /usr/bin/pwsh

ENV POWERSHELL_TELEMETRY_OPTOUT=1 \
    POWERSHELL_UPDATECHECK=Off \
    DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=false

# default environment processing
#ENV SUMO_ACCESS_ID=$SUMO_ACCESS_ID
#ENV SUMO_ACCESS_KEY=$SUMO_ACCESS_KEY
ENV SUMO_DEPLOYMENT=au

# run as a non-root user
RUN useradd --create-home --shell /usr/bin/pwsh sumo

COPY --chown=sumo:sumo examples /home/examples
COPY --chown=sumo:sumo docs /home/docs
COPY --chown=sumo:sumo sumo-content-powershell /home/sumo-content-powershell
COPY --chown=sumo:sumo dot.source.ps1 /home/dot.source.ps1

# setup a profile to import the module on launch
COPY --chown=sumo:sumo profile.ps1 /home/sumo/.config/powershell/profile.ps1

USER sumo
WORKDIR /home

ENTRYPOINT ["pwsh"]

# to execute your own custom script include this in the container using COPY or map a volume and modify the entrypoint e.g
# ENTRYPOINT ["pwsh","-File","/home/demo.ps1"]
