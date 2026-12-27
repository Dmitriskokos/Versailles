#!/bin/bash
# Tests of Resources/linux/versailles-install with the real dpkg, in a folder that stands in for the whole computer: nothing of this
# one is installed, and no password is asked. The packages are small and the key is made here and thrown away. It needs fakeroot.
set -euo pipefail
umask 022

HERE="$(cd "$(dirname "$0")/../.." && pwd)"
for tool in fakeroot dpkg-deb openssl; do command -v "$tool" > /dev/null || { echo "SKIP: $tool is not here"; exit 0; }; done
WORK="$(mktemp -d "${TMPDIR:-/tmp}/versailles-install-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export WORK ROOT="$WORK/computer"
PROGRAMS="$ROOT/usr/lib/versailles" KEPT="$ROOT/var/lib/versailles"
mkdir -p "$WORK/bin"

# The database of that folder in place of the one of this computer. `apt` finds what is missing and calls dpkg, which here is all.
real="$(command -v dpkg) --root=$ROOT --force-not-root --force-script-chrootless --log=$WORK/dpkg.log"
cat > "$WORK/bin/dpkg" <<END
#!/bin/sh
if [ "\$1" = --compare-versions ]; then exec $(command -v dpkg) "\$@"; fi
exec $real "\$@"
END
cat > "$WORK/bin/dpkg-query" <<END
#!/bin/sh
exec $(command -v dpkg-query) --admindir=$ROOT/var/lib/dpkg "\$@"
END
cat > "$WORK/bin/apt-get" <<END
#!/bin/sh
echo "\$*" >> "$WORK/asked"
[ ! -e "$WORK/is-busy" ] || { echo "E: Could not get lock /var/lib/dpkg/lock-frontend."; exit 100; }
[ ! -e "$WORK/is-offline" ] || { echo "E: Failed to fetch something"; exit 100; }
for package; do case "\$package" in *.deb) break ;; esac; done
if [ -e "$WORK/stops-halfway" ]; then rm "$WORK/stops-halfway"; [ ! -e "$WORK/is-offline-after" ] || mv "$WORK/is-offline-after" "$WORK/is-offline"; $real --unpack "\$package"; exit 100; fi
exec $real -i "\$package"
END
printf '#!/bin/sh\nwhile [ "$1" != -- ]; do echo "$1" >> "$WORK/became"; shift; done; shift; exec "$@"\n' > "$WORK/bin/setpriv"
chmod +x "$WORK/bin"/*
sed -e "s#^PATH=.*#PATH=$WORK/bin:/usr/sbin:/usr/bin:/sbin:/bin#" -e "s#^ROOT=.*#ROOT=$ROOT#" "$HERE/Resources/linux/versailles-install" > "$WORK/versailles-install"
chmod +x "$WORK/versailles-install"
key() { openssl ecparam -name prime256v1 -genkey -noout -out "$WORK/$1.pem"; openssl ec -in "$WORK/$1.pem" -pubout -out "$WORK/$1.pub" 2> /dev/null; }
key ours; key another

# package <version> <what the program does when it is only asked to start>
package() {
    local stage="$WORK/stage"
    rm -rf "$stage"
    mkdir -p "$stage/DEBIAN" "$stage/usr/lib/versailles" "$stage/usr/share/versailles"
    printf 'Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: Nobody <nobody@example.test>\nDescription: a test\n more of it\n' \
        "${3:-versailles}" "$1" > "$stage/DEBIAN/control"
    printf '#!/bin/sh\nif [ "$1" != upgrade ]; then rm -rf "$DPKG_ROOT/var/lib/versailles"; fi\n' > "$stage/DEBIAN/postrm"
    chmod 755 "$stage/DEBIAN/postrm"
    printf '#!/bin/sh\n%s\n' "$2" > "$stage/usr/lib/versailles/VersaillesLinuxApp"
    chmod 755 "$stage/usr/lib/versailles/VersaillesLinuxApp"
    cp "$WORK/ours.pub" "$stage/usr/lib/versailles/update-key.pem"
    echo "$1" > "$stage/usr/lib/versailles/version.txt"
    # Some computers leave the documents of the packages out.
    echo "a document" > "$stage/usr/lib/versailles/left-out"
    echo "only in $1" > "$stage/usr/share/versailles/only-$1"
    dpkg-deb --root-owner-group --build "$stage" "$WORK/versailles_$1_amd64.deb" > /dev/null
}
# publish <version> [key]: the digest of its package, and who says it is so.
publish() {
    list="$(cd "$WORK" && sha256sum "versailles_$1_amd64.deb" | base64 -w0)"
    signature="$(base64 -d <<< "$list" | openssl dgst -sha256 -sign "$WORK/${2:-ours}.pem" | base64 -w0)"
}
computer_with() {
    rm -rf "$ROOT" "$WORK/asked" "$WORK/became"
    mkdir -p "$ROOT/var/lib/dpkg/updates" "$ROOT/var/lib/dpkg/info" "$ROOT/var/lib"
    touch "$ROOT/var/lib/dpkg/status" "$WORK/asked"
    fakeroot "$WORK/bin/dpkg" -i "$WORK/versailles_$1_amd64.deb" > "$WORK/log" 2>&1 || { cat "$WORK/log" >&2; exit 1; }
}
asks() {
    CODE=0
    PKEXEC_UID="${PERSON-1000}" fakeroot "$WORK/versailles-install" "$@" < "${INPUT:-/dev/null}" > "$WORK/log" 2>&1 || CODE=$?
}
updates_to() { INPUT="$WORK/versailles_${2:-$1}_amd64.deb" asks install "$1" "$list" "$signature"; }

FAIL=0
check() {
    if "${@:2}"; then echo "  PASS: $1"; else echo "  FAIL: $1 (exit code $CODE)" >&2; sed 's/^/        /' "$WORK/log" >&2; FAIL=1; fi
}
# The whole of that version and nothing of another one, and nothing left behind.
has() {
    [[ "$("$WORK/bin/dpkg-query" -W -f '${db:Status-Status} ${Version}' versailles)" == "installed $1" && "$(cat "$PROGRAMS/version.txt")" == "$1" &&
        "$(ls "$ROOT/usr/share/versailles")" == "only-$1" && -z "$(ls -d "$KEPT"/work.* 2> /dev/null)" ]]
}
ended() { [[ "$CODE" == "$1" ]] && has "$2"; }
untouched() { ended "$1" 1.0.0 && [[ ! -s "$WORK/asked" && ! -e "$KEPT/previous.deb" && ! -e "$KEPT/refused" ]]; }
note() { [[ "$(cat "$KEPT/$1" 2> /dev/null)" == "$2" ]]; }

id 1000 > /dev/null 2>&1 || PERSON="$(id -u)"
says='echo'
package 1.0.0 "$says 1.0.0"; package 1.0.1 "$says 1.0.1"; package 1.0.2 "exit 127"; package 0.9.0 "$says 0.9.0"
cp "$WORK/versailles_1.0.1_amd64.deb" "$WORK/whole.deb"

echo "Only what who publishes signed, and newer"
computer_with 1.0.0
publish 1.0.1 another; updates_to 1.0.1
check "signed by another" untouched 10
publish 1.0.1; signature="$(base64 -w0 <<< "nothing")"; updates_to 1.0.1
check "a signature that is none" untouched 10
publish 1.0.1; list="$(base64 -d <<< "$list" | sed -e 's/^0/x/' -e 's/^[^x]/0/' -e 's/^x/1/' | base64 -w0)"; updates_to 1.0.1
check "a list changed after it was signed" untouched 10
publish 1.0.2; updates_to 1.0.1
check "the list of another version" untouched 11
publish 1.0.1; updates_to 1.0.1 1.0.2
check "another package than the one of the list" untouched 11
head -c 300 "$WORK/whole.deb" > "$WORK/versailles_1.0.1_amd64.deb"; updates_to 1.0.1
check "half a package" untouched 11
publish 0.9.0; updates_to 0.9.0
check "an older one" untouched 12
publish 1.0.0; updates_to 1.0.0
check "the one that is here" untouched 12
cp "$WORK/versailles_0.9.0_amd64.deb" "$WORK/versailles_1.0.1_amd64.deb"; publish 1.0.1; updates_to 1.0.1
check "an older one with the name of a newer" untouched 12
package 1.0.1 "$says 1.0.1" another; publish 1.0.1; updates_to 1.0.1
check "a package of another program" untouched 12
cp "$WORK/whole.deb" "$WORK/versailles_1.0.1_amd64.deb"; publish 1.0.1
for version in 1.0 1.0.1~x "1.0.1 -o x=y" ../1.0.1 --help; do updates_to "$version" 1.0.1; check "not a version: $version" untouched 12; done
PERSON="" asks back; check "not by pkexec" untouched 2
PERSON=0 asks back; check "nor by the administrator" untouched 2
asks install 1.0.1; check "half of what it needs" untouched 2
asks /tmp/any.deb; check "a file" untouched 2
asks back; check "nothing to go back to" untouched 14

echo "In, and back"
touch "$WORK/is-busy"; updates_to 1.0.1; rm "$WORK/is-busy"
check "another installer is at work" ended 13 1.0.0
touch "$WORK/is-offline"; updates_to 1.0.1; rm "$WORK/is-offline"
check "something of the system does not come" ended 14 1.0.0
check "and that version may be tried again" test ! -e "$KEPT/refused"
rm -f "$WORK/asked" "$PROGRAMS/left-out"; updates_to 1.0.1
check "the new one is in" ended 0 1.0.1
check "it waits for another installer, and takes no program out" grep -qF -- "-y --no-remove -o DPkg::Lock::Timeout=60" "$WORK/asked"
check "it was started by the person" grep -qx -- "${PERSON:-1000}" "$WORK/became"
check "the one before is kept" note previous 1.0.0
asks back
check "back to the one before" ended 0 1.0.0
check "the one that did not serve is known" note refused 1.0.1
asks back
check "only once" ended 14 1.0.0
check "with its own files as they were" cmp "$PROGRAMS/VersaillesLinuxApp" <(printf '#!/bin/sh\necho 1.0.0\n')
updates_to 1.0.1
check "asked for again it goes in" ended 0 1.0.1
check "and is not refused any more" test ! -e "$KEPT/refused"

echo "One that does not start"
computer_with 1.0.0
publish 1.0.2; updates_to 1.0.2
check "the one before comes back by itself" ended 15 1.0.0
check "and the new one is known" note refused 1.0.2
check "nothing is kept to go back to" test ! -e "$KEPT/previous.deb"
package 1.0.2 "$says 1.0.1"; publish 1.0.2; updates_to 1.0.2
check "one that says it is another" ended 15 1.0.0
publish 1.0.1; touch "$WORK/stops-halfway"; updates_to 1.0.1
check "one that stopped halfway" ended 15 1.0.0
touch "$WORK/stops-halfway" "$WORK/is-offline-after"; updates_to 1.0.1; rm -f "$WORK/is-offline"
check "and with nothing of the system to help it" ended 15 1.0.0
fakeroot "$WORK/bin/dpkg" -r versailles > "$WORK/log" 2>&1
check "taken out, nothing of it stays" test ! -e "$KEPT"
exit "$FAIL"
