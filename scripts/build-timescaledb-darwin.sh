#!/bin/bash
set -ex

ARCH_NAME=amd64

while getopts "v:t:a:" opt; do
    case $opt in
    v) PG_VERSION=$OPTARG ;;
    t) TSDB_VERSION=$OPTARG ;;
    a) ARCH_NAME=$OPTARG ;;
    \?) exit 1 ;;
    esac
done

if [ -z "$PG_VERSION" ] ; then
  echo "Postgres version parameter is required!" && exit 1;
fi
if [ -z "$TSDB_VERSION" ] ; then
  echo "TimescaleDB version parameter is required!" && exit 1;
fi
if [ "$ARCH_NAME" != "amd64" ] && [ "$ARCH_NAME" != "arm64v8" ] ; then
  echo "Architecture $ARCH_NAME is not supported for Darwin!" && exit 1;
fi

if [ "$ARCH_NAME" = "amd64" ] ; then
  NORM_ARCH_NAME="x86_64"
else
  NORM_ARCH_NAME="arm_64"
fi

FILE_NAME="postgresql-$PG_VERSION-osx-binaries.zip"

DIST_DIR=$PWD/dist
PKG_DIR=$PWD/package
TRG_DIR=$PWD/bundle
TSDB_DIR=$PWD/timescaledb-src

mkdir -p $DIST_DIR $TRG_DIR

[ -e $DIST_DIR/$FILE_NAME ] || curl -sL -o $DIST_DIR/$FILE_NAME "https://get.enterprisedb.com/postgresql/$FILE_NAME"

rm -rf $PKG_DIR && mkdir -p $PKG_DIR
unzip -q -d $PKG_DIR $DIST_DIR/$FILE_NAME

# Download and build TimescaleDB
curl -sL -o timescaledb.tar.gz "https://github.com/timescale/timescaledb/archive/refs/tags/$TSDB_VERSION.tar.gz"
rm -rf $TSDB_DIR && mkdir -p $TSDB_DIR
tar -xf timescaledb.tar.gz -C $TSDB_DIR --strip-components 1

cd $TSDB_DIR

# Use the correct macOS SDK (pre-built PG may reference an older one)
SYSROOT=$(xcrun --show-sdk-path)
export SDKROOT="$SYSROOT"

# Find OpenSSL from Homebrew if available
OPENSSL_PREFIX=""
if command -v brew >/dev/null 2>&1; then
  OPENSSL_PREFIX="$(brew --prefix openssl 2>/dev/null || true)"
fi

# Create a pg_config wrapper that fixes stale sysroot paths from pre-built PG
REAL_PG_CONFIG="$PKG_DIR/pgsql/bin/pg_config"
WRAPPER_DIR=$(mktemp -d)
cat > "$WRAPPER_DIR/pg_config" << PGEOF
#!/bin/bash
"$REAL_PG_CONFIG" "\$@" | sed "s|-isysroot [^ ]*|-isysroot $SYSROOT|g"
PGEOF
chmod +x "$WRAPPER_DIR/pg_config"
export PATH="$WRAPPER_DIR:$PKG_DIR/pgsql/bin:$PATH"

# Build cmake flags
CMAKE_EXTRA_C_FLAGS=""
CMAKE_EXTRA_LD_FLAGS=""
OPENSSL_OPTS=""
if [ -n "$OPENSSL_PREFIX" ] && [ -d "$OPENSSL_PREFIX" ]; then
  CMAKE_EXTRA_C_FLAGS="-I${OPENSSL_PREFIX}/include"
  CMAKE_EXTRA_LD_FLAGS="-L${OPENSSL_PREFIX}/lib"
  OPENSSL_OPTS="-DOPENSSL_ROOT_DIR=${OPENSSL_PREFIX}"
fi

cmake -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DREGRESS_CHECKS=OFF \
    -DAPACHE_ONLY=1 \
    -DSEND_TELEMETRY_DEFAULT=OFF \
    -DPG_CONFIG:FILEPATH="$WRAPPER_DIR/pg_config" \
    -DCMAKE_C_FLAGS="${CMAKE_EXTRA_C_FLAGS}" \
    -DCMAKE_SHARED_LINKER_FLAGS="${CMAKE_EXTRA_LD_FLAGS}" \
    ${OPENSSL_OPTS}

cmake --build build --parallel $(sysctl -n hw.ncpu)
cmake --install build

# Package the result
cd $PKG_DIR/pgsql

tar -cJvf $TRG_DIR/postgres-darwin-$NORM_ARCH_NAME.txz \
    share/postgresql \
    $([ -f lib/libiconv.2.dylib ] && echo lib/libiconv.2.dylib || echo ) \
    $([ -f lib/libicudata.dylib ] && echo lib/libicudata*.dylib lib/libicui18n*.dylib lib/libicuuc*.dylib || echo ) \
    $([ -f lib/libncursesw.6.dylib ] && echo lib/libncurses*.dylib || echo ) \
    $([ -f lib/liblz4.dylib ] && echo lib/liblz*.dylib || echo ) \
    $([ -f lib/libgssapi_krb5.dylib ] && echo lib/libgssapi_krb5.*.*.dylib || echo ) \
    $([ -f lib/libkrb5.dylib ] && echo lib/libkrb5.*.*.dylib || echo ) \
    $([ -f lib/libkrb5support.dylib ] && echo lib/libkrb5support.*.*.dylib || echo ) \
    $([ -f lib/libk5crypto.dylib ] && echo lib/libk5crypto.*.*.dylib || echo ) \
    $([ -f lib/libcom_err.dylib ] && echo lib/libcom_err.*.*.dylib || echo ) \
    $([ -f lib/libintl.dylib ] && echo lib/libintl.*.dylib || echo ) \
    lib/libz*.dylib \
    lib/libpq*.dylib \
    lib/libuuid*.dylib \
    lib/libxml2*.dylib \
    lib/libssl*.dylib \
    lib/libcrypto*.dylib \
    lib/libedit*.dylib \
    lib/postgresql/*.* \
    bin/initdb \
    bin/pg_ctl \
    bin/postgres
