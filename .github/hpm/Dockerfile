FROM ubuntu:24.04
SHELL ["/bin/bash", "-eo", "pipefail", "-c"]
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential ca-certificates cmake curl git libmpc3 libzstd1 ninja-build \
    python3 python3-yaml python3-jinja2 xz-utils zlib1g && rm -rf /var/lib/apt/lists/*

# Same Linux compiler archive as the Alliance-HPM-Dev environment.
ENV GNURISCV_TOOLCHAIN_PATH=/opt/riscv
ENV PATH=/opt/riscv/bin:$PATH
RUN curl -fsSL --retry 4 -o /tmp/gcc.tar.xz \
    https://github.com/riscv-collab/riscv-gnu-toolchain/releases/download/2026.02.13/riscv32-elf-ubuntu-24.04-gcc.tar.xz && \
    echo 'd59bdb85ece0933570cb0885c97f08a8937a83c83ac9d54975d16ccc7af533fa  /tmp/gcc.tar.xz' | sha256sum -c - && \
    mkdir -p /opt/riscv && tar -xJf /tmp/gcc.tar.xz --strip-components=1 -C /opt/riscv && \
    rm /tmp/gcc.tar.xz && riscv32-unknown-elf-gcc --version

ENV HPM_SDK_BASE=/opt/hpm_sdk HPMDEV_SDK_DIR=/opt/hpm_sdk
COPY hpm.patch patched.sha256 /tmp/
RUN git clone -q --depth 1 --branch v1.12.1 https://github.com/hpmicro/hpm_sdk.git /opt/hpm_sdk && \
    cd /opt/hpm_sdk && test "$(git rev-parse HEAD)" = 12bd92495abeed7f0a908c589e60974267c0506b && \
    git apply --unidiff-zero /tmp/hpm.patch && sha256sum -c /tmp/patched.sha256 && \
    rm -rf .git samples docs
