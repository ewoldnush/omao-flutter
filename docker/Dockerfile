ARG UBUNTU_IMAGE=ubuntu:24.04
FROM ${UBUNTU_IMAGE} AS flutter-test

ARG FLUTTER_VERSION
ARG FLUTTER_REVISION
ARG TARGETARCH
RUN test "${TARGETARCH}" = amd64

ENV DEBIAN_FRONTEND=noninteractive \
    FLUTTER_ROOT=/opt/flutter \
    PUB_CACHE=/cache/pub \
    CI=true \
    FLUTTER_SUPPRESS_ANALYTICS=true \
    DART_SUPPRESS_ANALYTICS=true \
    PATH=/opt/flutter/bin:/cache/pub/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils zip python3 rsync gosu util-linux \
    libglu1-mesa libgtk-3-0t64 libnss3 libasound2t64 libsqlite3-0 \
    fontconfig fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 flutter \
    && useradd --uid 10001 --gid flutter --create-home flutter \
    && mkdir -p /opt/flutter /cache/pub /workspace \
    && chown flutter:flutter /opt/flutter /cache/pub /workspace

USER flutter
RUN git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git /opt/flutter \
    && test "$(git -C /opt/flutter rev-parse HEAD)" = "${FLUTTER_REVISION}" \
    && flutter config --no-analytics \
    && flutter precache --linux --no-android --no-ios --no-web --no-windows --no-macos \
    && flutter --version

USER root
COPY docker/test-entrypoint.sh /usr/local/bin/omao-test
COPY docker/runtime_config.py /usr/local/lib/omao/runtime_config.py
RUN chmod 755 /usr/local/bin/omao-test
WORKDIR /workspace
LABEL org.opencontainers.image.title="OMAO Flutter Development and Tests" \
    org.opencontainers.image.description="Flutter SDK and isolated OMAO development/test workspace" \
    org.opencontainers.image.version="${FLUTTER_VERSION}" \
    io.omao.flutter.revision="${FLUTTER_REVISION}"
ENTRYPOINT ["/usr/local/bin/omao-test"]
CMD ["doctor"]
