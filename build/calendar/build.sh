#!/bin/bash
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
# Builds the two calendar packages of Flashlight (see build/calendar.md):
#   roundcube-kolab-calendar-<version>-<build>.tar.gz  the Kolab calendar plugins (calendar, libcalendaring,
#       libkolab) with our patches, their PHP libraries in libkolab/vendor and the compiled Elastic styles
#   sabredav-<version>-<build>.tar.gz  the vendor/ folder of the CalDAV server (SabreDAV and its libraries)
# Runs as a normal user on AlmaLinux 10 with git and php-cli; writes only to the output folder given.
# Usage: build.sh OUTPUT_FOLDER
set -euo pipefail

KOLAB_REPO=https://git.kolab.org/diffusion/RPK/roundcubemail-plugins-kolab.git
KOLAB_VERSION=3.6.1
KOLAB_COMMIT=ca804db0a37dec164595d26574bb38802ee725aa
SABREDAV_VERSION=4.7.1
BUILD=fl11
# Roundcube's own Elastic sources, which the plugins' styles are compiled against (the release's package)
RC_TAR=roundcubemail-1.7.7-complete.tar.gz
RC_URL=https://flashlight-mail-server.s3.us-west-2.amazonaws.com/v1.4/packages/$RC_TAR
RC_SHA256=cc9358a27cda7b3e62c4b6758897bc0f132fe58420d02b2e842be7e10a1dd3fb
COMPOSER_VERSION=2.11.3
COMPOSER_SHA256=04f8b003da4e3a2459056591fbfebd02b4dc3e5adeb158616b90cf55a65113ec

here=$(cd "$(dirname "$0")" && pwd)
out=$(mkdir -p "${1:?usage: build.sh OUTPUT_FOLDER}" && cd "$1" && pwd)
work=$out/work
rm -rf "$work" && mkdir "$work" && cd "$work"

curl -sSfLo composer.phar https://getcomposer.org/download/$COMPOSER_VERSION/composer.phar
echo "$COMPOSER_SHA256  composer.phar" | sha256sum -c --quiet
composer() { php "$work/composer.phar" --no-interaction --no-progress "$@"; }

# Kolab's plugins at the release commit, with our patches
git clone -q "$KOLAB_REPO" kolab
git -C kolab -c advice.detachedHead=false checkout -q "$KOLAB_COMMIT"
for p in "$here"/patches/*.patch; do
  git -C kolab apply --check "$p"
  git -C kolab apply "$p"
  echo "applied $(basename "$p")"
done
mkdir -p pkg
for p in calendar libcalendaring libkolab; do
  cp -r kolab/plugins/$p pkg/
  rm -rf pkg/$p/tests
done

# their PHP libraries (exact versions from composer.lock), inside libkolab
mkdir libs && cp "$here"/kolab/composer.json "$here"/kolab/composer.lock libs/
composer install -q --no-dev --working-dir=libs
mv libs/vendor pkg/libkolab/vendor

# the Elastic styles: libkolab.less imports Roundcube's sources four folders up, so it is compiled in place
# under a copy of Roundcube's skins (with less.php: lessc would need Node.js)
curl -sSfLo $RC_TAR "$RC_URL"
echo "$RC_SHA256  $RC_TAR" | sha256sum -c --quiet
mkdir rc tree && tar xzf $RC_TAR -C rc --strip-components=1
mkdir tree/plugins && cp -r rc/skins tree/ && cp -r pkg/libkolab tree/plugins/
mkdir less && cp "$here"/less/composer.json "$here"/less/composer.lock less/
composer install -q --no-dev --working-dir=less
php -r 'require $argv[1]; $p = new Less_Parser(["compress" => true, "relativeUrls" => true]);
  $p->parseFile($argv[2], ""); echo $p->getCss();' \
  less/vendor/autoload.php tree/plugins/libkolab/skins/elastic/libkolab.less > pkg/libkolab/skins/elastic/libkolab.css
[ -s pkg/libkolab/skins/elastic/libkolab.css ]

# SabreDAV for the CalDAV server
mkdir dav && cp "$here"/dav/composer.json "$here"/dav/composer.lock dav/
composer install -q --no-dev --working-dir=dav

# archives with fixed owners, order and times (the release commit's time), so a rebuild gives the same files
stamp=@$(git -C kolab log -1 --format=%ct)
pack() { # archive folder entries...
  local name=$1 dir=$2; shift 2
  tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="$stamp" -cf - -C "$dir" "$@" | gzip -9n > "$out/$name"
}
pack roundcube-kolab-calendar-$KOLAB_VERSION-$BUILD.tar.gz pkg calendar libcalendaring libkolab
pack sabredav-$SABREDAV_VERSION-$BUILD.tar.gz dav vendor
cd "$out" && rm -rf "$work"
sha256sum roundcube-kolab-calendar-$KOLAB_VERSION-$BUILD.tar.gz sabredav-$SABREDAV_VERSION-$BUILD.tar.gz
