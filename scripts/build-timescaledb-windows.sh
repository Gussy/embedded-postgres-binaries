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
if [ "$ARCH_NAME" != "amd64" ] ; then
  echo "Architecture $ARCH_NAME is not supported for Windows!" && exit 1;
fi

NORM_ARCH_NAME="x86_64"

FILE_NAME="postgresql-$PG_VERSION-windows-x64-binaries.zip"

DIST_DIR=$PWD/dist
PKG_DIR=$PWD/package
TRG_DIR=$PWD/bundle
TSDB_DIR=$PWD/timescaledb-src

mkdir -p $DIST_DIR $TRG_DIR

[ -e $DIST_DIR/$FILE_NAME ] || wget -O $DIST_DIR/$FILE_NAME "https://get.enterprisedb.com/postgresql/$FILE_NAME"

rm -rf $PKG_DIR && mkdir -p $PKG_DIR
unzip -q -d $PKG_DIR $DIST_DIR/$FILE_NAME

# Download and build TimescaleDB
wget -O timescaledb.tar.gz "https://github.com/timescale/timescaledb/archive/refs/tags/$TSDB_VERSION.tar.gz"
rm -rf $TSDB_DIR && mkdir -p $TSDB_DIR
tar -xf timescaledb.tar.gz -C $TSDB_DIR --strip-components 1

cd $TSDB_DIR

# Convert PKG_DIR to Windows path for cmake
PG_WIN_DIR=$(cygpath -w "$PKG_DIR/pgsql" 2>/dev/null || echo "$PKG_DIR/pgsql")

cmake -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DREGRESS_CHECKS=OFF \
    -DAPACHE_ONLY=1 \
    -DSEND_TELEMETRY_DEFAULT=OFF \
    -DPostgreSQL_ROOT="$PG_WIN_DIR" \
    -DCMAKE_INSTALL_PREFIX="$PG_WIN_DIR"

cmake --build build --config Release --parallel
cmake --install build --config Release

# Package the result
cd $PKG_DIR/pgsql

tar -cJvf $TRG_DIR/postgres-windows-$NORM_ARCH_NAME.txz \
    share \
    $([ -f lib/libiconv.lib ] && echo lib/libiconv.lib || echo lib/iconv.lib) \
    lib/libxml2.lib \
    $([ -f lib/ssleay32.lib ] && echo lib/ssleay32.lib lib/ssleay32MD.lib || echo lib/libssl.lib lib/libcrypto.lib) \
    lib/*.dll \
    bin/initdb.exe \
    bin/pg_ctl.exe \
    bin/postgres.exe \
    bin/*.dll
