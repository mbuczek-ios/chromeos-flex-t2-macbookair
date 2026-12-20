FROM debian:trixie
# Kernel build (LLVM, x86_64) + image assembly tools
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git make bc bison flex libelf-dev libssl-dev python3 clang lld llvm cpio kmod rsync patch ca-certificates xz-utils zstd fdisk attr curl && rm -rf /var/lib/apt/lists/*
