#!/bin/bash
# Packages Versailles for Ubuntu 26.04 with GNOME: builds the app and puts it, the extension of the shell and the Settings
# window in a .deb. Everything lands in ~/.versailles-build/, outside the repository.
#
# Usage: scripts/package-linux.sh [--diagnostics] [VERSION]
#
#   --diagnostics   adds the command `versailles-linux`. For a test machine, never for people: the version says so.
#
# Needs, besides Swift: libglib2.0-dev libsecret-1-dev libpng-dev libturbojpeg0-dev libpulse-dev libsqlite3-dev dpkg-dev
set -euo pipefail
# What is installed is written by the administrator alone, whatever the one who packages it has set.
umask 022
cd "$(dirname "$0")/.."

PROGRAMS=(VersaillesLinuxApp)
if [[ "${1:-}" == --diagnostics ]]; then PROGRAMS+=(versailles-linux); shift; fi
(( $# <= 1 )) || { echo "usage: scripts/package-linux.sh [--diagnostics] [VERSION]" >&2; exit 2; }
VERSION="${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//')}"
VERSION="${VERSION:-0.0.0}"
[[ "$VERSION" =~ ^[0-9][0-9A-Za-z.+~]*$ ]] || { echo "package-linux: '$VERSION' is not a version" >&2; exit 2; }
# With "~" it comes before the version for people, so that one always takes its place.
(( ${#PROGRAMS[@]} == 1 )) || VERSION+="~diagnostics"
ARCH="$(dpkg --print-architecture)"
OUT="$HOME/.versailles-build"
STAGE="$OUT/linux/versailles"
EXTENSION="versailles@versailles.dev"
APP="dev.versailles.Versailles"

# The new build system of Swift 6.4 stops at the planning of this package.
BUILD=(swift build --build-system native -c release --static-swift-stdlib --scratch-path "$OUT/linux/swift")
for product in "${PROGRAMS[@]}"; do "${BUILD[@]}" --product "$product"; done
BIN="$("${BUILD[@]}" --show-bin-path)"

rm -rf "$STAGE"
LIB="$STAGE/usr/lib/versailles" SHARE="$STAGE/usr/share"
SHELL_FOLDER="$SHARE/gnome-shell/extensions/$EXTENSION"
install -d "$LIB" "$SHELL_FOLDER" "$STAGE/DEBIAN"
install -m 755 -s "${PROGRAMS[@]/#/$BIN/}" "$LIB/"
install -m 644 Resources/linux/settings.js Resources/linux/settings-view.js Resources/linux/settings.css Resources/linux/settings-scenes.js Resources/NameSound/versailles.f16 "$LIB/"
printf '%s\n' "$VERSION" > "$LIB/version.txt"
install -m 644 "Resources/linux/$EXTENSION"/* "$SHELL_FOLDER/"
install -m 644 "Resources/linux/$EXTENSION/look.js" "Resources/linux/$EXTENSION/motion.js" "$LIB/"
# Of whoever builds it, who may have left a copy there.
rm -f "$SHELL_FOLDER/development.js"
install -m 644 Resources/AppIcon/AppIcon.svg "$SHELL_FOLDER/versailles.svg"
if (( ${#PROGRAMS[@]} > 1 )); then
    install -d "$STAGE/usr/bin"
    ln -s ../lib/versailles/versailles-linux "$STAGE/usr/bin/versailles-linux"
fi
install -D -m 644 Resources/AppIcon/AppIcon.svg "$SHARE/icons/hicolor/scalable/apps/$APP.svg"
install -D -m 644 "Resources/linux/$APP.desktop" "$SHARE/applications/$APP.desktop"
install -D -m 644 LICENSE "$SHARE/doc/versailles/copyright"
install -m 644 NOTICE "$SHARE/doc/versailles/NOTICE"

# The libraries the programs are linked to, with the versions they need.
install -d "$OUT/linux/deps/debian"
printf 'Source: versailles\n\nPackage: versailles\nArchitecture: any\n' > "$OUT/linux/deps/debian/control"
LIBRARIES="$(cd "$OUT/linux/deps" && dpkg-shlibdeps -O "${PROGRAMS[@]/#/$LIB/}" | sed -n 's/^shlibs:Depends=//p')"

cat > "$STAGE/DEBIAN/control" <<END
Package: versailles
Version: $VERSION
Architecture: $ARCH
Maintainer: The Versailles Authors <noreply@github.com>
Installed-Size: $(du -sk "$STAGE/usr" | cut -f1)
Depends: $LIBRARIES, gnome-shell (>= 50~), gnome-shell (<< 51~), gjs, gir1.2-gtk-4.0, gir1.2-adw-1, at-spi2-core, espeak-ng, curl, tar, bzip2, unzip, ca-certificates
Recommends: gnome-keyring
Section: utils
Priority: optional
Homepage: https://github.com/graseeel/Versailles
Description: voice assistant that reads the screen and acts on it
 Say or type what you want done, and Versailles does it in the programs you
 already use: it opens, clicks, writes and answers.
 .
 After installing, log out and in again: GNOME turns the extension on then.
END

DEB="$OUT/versailles_${VERSION}_$ARCH.deb"
dpkg-deb --root-owner-group --build "$STAGE" "$DEB" >/dev/null
echo "$DEB"
