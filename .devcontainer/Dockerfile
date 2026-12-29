FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# Under $HOME so the Linux-host UID remap keeps it writable.
ENV FLUTTER_HOME=/home/vscode/flutter
ENV PATH=$FLUTTER_HOME/bin:$PATH

COPY .fvmrc /tmp/.fvmrc

USER vscode
RUN git clone --depth 1 --branch "$(jq -er .flutter /tmp/.fvmrc)" https://github.com/flutter/flutter.git "$FLUTTER_HOME" \
    && flutter precache --universal
