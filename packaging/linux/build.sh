#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
: "${VERSION:?Set VERSION to vMAJOR.MINOR.PATCH}"
: "${COMMIT:?Set COMMIT to the full source commit}"
: "${GOARCH:?Set GOARCH to amd64 or arm64}"
[[ $VERSION =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || {
    echo "VERSION must be a stable vMAJOR.MINOR.PATCH tag." >&2; exit 1;
}
[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || {
    echo "COMMIT must be the full source commit." >&2; exit 1;
}
[[ $GOARCH == amd64 || $GOARCH == arm64 ]] || {
    echo "GOARCH must be amd64 or arm64." >&2; exit 1;
}
output=$(realpath -m "${1:?Supply an output directory}")
mkdir -p "$output"
export STAGE_DIR
STAGE_DIR="$PWD/.package-stage-$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
mkdir "$STAGE_DIR"
trap 'rm -rf "$STAGE_DIR"' EXIT
for executable in fleetcfgd fleetcfg; do
    CGO_ENABLED=0 GOOS=linux go build -trimpath -buildvcs=false \
        -ldflags "-s -w -X main.version=$VERSION -X main.commit=$COMMIT" \
        -o "$STAGE_DIR/$executable" "./cmd/$executable"
done
# Packaged units use /usr/bin; the manual archive retains /usr/local/bin.
sed 's@/usr/local/bin/fleetcfgd@/usr/bin/fleetcfgd@' deploy/fleetcfgd.service > "$STAGE_DIR/fleetcfgd.service"
rpm_arch=x86_64
[[ $GOARCH == amd64 ]] || rpm_arch=aarch64
nfpm package --config packaging/linux/nfpm.yaml --packager deb \
    --target "$output/fleetcfgd_${VERSION#v}_${GOARCH}.deb"
nfpm package --config packaging/linux/nfpm.yaml --packager rpm \
    --target "$output/fleetcfgd-${VERSION#v}-1.$rpm_arch.rpm"
name="fleetcfgd-$VERSION-linux-$GOARCH"
package="$STAGE_DIR/$name"
mkdir -p "$package/bin" "$package/deploy" "$package/packaging/linux"
cp "$STAGE_DIR/fleetcfgd" "$STAGE_DIR/fleetcfg" "$package/bin/"
cp README.md LICENSE "$package/"
cp -R docs "$package/"
cp deploy/fleetcfgd.service "$package/deploy/"
cp packaging/linux/config.example.json "$package/packaging/linux/"
tar -czf "$output/$name.tar.gz" -C "$STAGE_DIR" "$name"
(cd "$output" && sha256sum --text "$name.tar.gz" "fleetcfgd_${VERSION#v}_${GOARCH}.deb" \
    "fleetcfgd-${VERSION#v}-1.$rpm_arch.rpm" > SHA256SUMS)
