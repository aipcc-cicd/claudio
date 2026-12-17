# SPDX-License-Identifier: Apache-2.0
# Matching builder from the agentic/pi 1.7.0 image labels.
FROM registry.access.redhat.com/hi/nodejs:26-builder@sha256:494a78c67865d736302d08d0acb12838340b57fa7bbca327ea26ebb0341ad17d AS builder
FROM quay.io/aipcc/base-images/agentic/pi@sha256:d392350143a6309e6882695ae8a82ef0a124a78a6c7ad333d8003d4175e40d07
USER 0
RUN --mount=type=bind,from=builder,target=/builder \
    ln -s /builder/usr/bin/systemd-sysusers /usr/bin/systemd-sysusers && \
    LD_LIBRARY_PATH=/builder/lib64:/builder/usr/lib64 \
    RPM_CONFIGDIR=/builder/usr/lib/rpm \
    /builder/usr/bin/dnf install -y --installroot=/ \
      --setopt=reposdir=/builder/etc/yum.repos.d \
      --setopt=install_weak_deps=False --setopt=tsflags=nodocs \
      python3 python3-pip skopeo podman unzip gzip git jq curl tar which \
    && rm /usr/bin/systemd-sysusers \
    && rm -rf /var/cache/dnf /var/cache/yum /var/cache/libdnf5 /var/log/dnf5.log /run/dnf

ARG SKILLS_REV=cef2437a41d4f11b36e2edaa810ff5ea00c3de61
RUN git init /usr/local/share/productization-skills \
    && cd /usr/local/share/productization-skills \
    && git fetch --depth=1 https://github.com/opendatahub-io/productization-skills.git "$SKILLS_REV" \
    && git checkout --detach FETCH_HEAD && test "$(git rev-parse HEAD)" = "$SKILLS_REV" \
    && rm -rf .git

# jira-utilities no longer has Python dependencies; its legacy requirements
# symlink in v0.9.1 is dangling. Install the remaining requirements together.
RUN cd /usr/local/share/productization-skills/productization-plugin/tools \
    && pip3 install --no-cache-dir -r python/pmc-discovery-requirements.txt -r python/slack-requirements.txt
# OpenShell seeds /sandbox as the workload UID/GID. Keep private installer
# state (gh, acli, gcloud) out of that tree, not world-readable.
ENV INSTALL_DIR=/usr/local/bin HOME=/tmp/claudio-build-home
RUN mkdir -p "$HOME"
RUN cd /usr/local/share/productization-skills/productization-plugin/tools \
    && bash kubectl/install.sh && bash kubectl-ka/install.sh
RUN cd /usr/local/share/productization-skills/productization-plugin/tools \
    && bash gh/install.sh && bash glab/install.sh && bash yq/install.sh
RUN cd /usr/local/share/productization-skills/productization-plugin/tools \
    && bash tkn/install.sh && bash kustomize/install.sh && bash uv/install.sh
RUN cd /usr/local/share/productization-skills/productization-plugin/tools \
    && bash acli/install.sh && bash google-workspace-cli/install.sh && bash aws-cli/install.sh

ARG TARGETARCH
ARG GCLOUD_V=591.0.0
RUN case "$TARGETARCH" in amd64) arch=x86_64 ;; arm64) arch=arm ;; *) exit 1 ;; esac \
    && curl -fsSL --retry 2 "https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-${GCLOUD_V}-linux-${arch}.tar.gz" -o /tmp/gcloud.tar.gz \
    && tar -xzf /tmp/gcloud.tar.gz -C /opt && rm /tmp/gcloud.tar.gz \
    && ln -s /opt/google-cloud-sdk/bin/gcloud /usr/local/bin/gcloud \
    && gcloud version \
    && rm -rf /tmp/claudio-build-home
ENV HOME=/sandbox

# Cloud provisioning is opt-in: keep the skill and its provider cache together.
ARG INSTALL_MAPT=false
RUN cd /usr/local/share/productization-skills/productization-plugin && \
    case "$INSTALL_MAPT" in \
      true) PULUMI_HOME=/sandbox/.pulumi bash tools/mapt/install.sh \
            && test -d /sandbox/.pulumi/plugins && chown -R 1001:0 /sandbox/.pulumi ;; \
      false) rm -rf skills/mapt-provisioner tools/mapt ;; \
      *) echo "INSTALL_MAPT must be true or false" >&2; exit 1 ;; \
    esac

RUN mkdir -p /sandbox/.config /sandbox/.pi/agent \
    && chown -R 1001:0 /sandbox/.config /sandbox/.pi \
    && chmod -R g=u /sandbox/.config /sandbox/.pi
COPY scripts/run-pi.py /usr/local/bin/run-pi.py
COPY conf/pi/ /sandbox/.pi/agent/
ARG SOURCE_COMMIT
ARG SOURCE_URL
LABEL org.opencontainers.image.revision="$SOURCE_COMMIT" \
      org.opencontainers.image.source="$SOURCE_URL" \
      claudio.revision="$SOURCE_COMMIT" \
      claudio.skills-revision="$SKILLS_REV"
USER 1001
ENTRYPOINT ["python3", "/usr/local/bin/run-pi.py", "pi", "--print", "--mode", "json", "--no-session", "--no-extensions", "--no-context-files", "--append-system-prompt", "/sandbox/.pi/agent/AGENTS.md", "--skill", "/usr/local/share/productization-skills/productization-plugin/skills"]
CMD []
