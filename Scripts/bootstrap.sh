#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
prefix="$PWD/.deps"
mkdir -p "$prefix"
cd "$prefix"
source_archive() {
  if [[ ! -f "$1.tar.gz" ]] || ! echo "$3  $1.tar.gz" | shasum -a 256 -c - >/dev/null; then
    curl -fsSL --retry 2 "$2" -o "$1.tar.gz"
  fi
  echo "$3  $1.tar.gz" | shasum -a 256 -c -
  local directory="${4:-$1}"
  mkdir -p "$directory"
  tar xzf "$1.tar.gz" --strip-components=1 -C "$directory"
}
source_archive ssh https://libssh2.org/download/libssh2-1.11.1.tar.gz d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7
source_archive git https://codeload.github.com/libgit2/libgit2/tar.gz/refs/tags/v1.9.7 1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7
export MACOSX_DEPLOYMENT_TARGET=14.0
# OpenSSL embeds its configured prefix in libcrypto. Stage the build separately.
stage="$prefix/openssl-stage"
ssl="$stage/var/empty/agm"
if [[ ! -f "$ssl/lib/libcrypto.a" ]]; then
  source_archive crypto https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03 crypto-portable
  (
    cd crypto-portable
    ./Configure no-shared no-tests no-module no-dso no-filenames no-autoload-config --prefix=/var/empty/agm --libdir=lib
    make -j 6 build_libs
    make install_dev DESTDIR="$stage"
  )
fi
export CMAKE_PREFIX_PATH="$ssl"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$ssl/lib/pkgconfig"
common=("-DCMAKE_C_FLAGS=-ffile-prefix-map=\"$prefix\"=dependencies" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5)
cmake --fresh -S ssh -B ssh-build "${common[@]}" -DCRYPTO_BACKEND=OpenSSL -DOPENSSL_ROOT_DIR="$ssl" -DOPENSSL_USE_STATIC_LIBS=TRUE -DENABLE_ZLIB_COMPRESSION=OFF
cmake --build ssh-build -j 6 --target install
cmake --fresh -S git -B git-build "${common[@]}" -DUSE_SSH=libssh2 -DUSE_HTTPS=SecureTransport -DBUILD_CLI=OFF -DUSE_GSSAPI=OFF -DUSE_BUNDLED_ZLIB=ON -DREGEX_BACKEND=builtin -DUSE_AUTH_NTLM=OFF -DUSE_AUTH_NEGOTIATE=OFF
cmake --build git-build -j 6 --target install
/usr/bin/libtool -static -o lib/libagmtransport.a lib/libgit2.a lib/libssh2.a "$ssl/lib/libcrypto.a"
