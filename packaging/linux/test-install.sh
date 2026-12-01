#!/usr/bin/env bash
set -euo pipefail

verify_cli_on_path() {
    local installed=${1:?Supply the installed CLI path}
    local resolved
    resolved=$(command -v fleetcfg) || {
        echo "Installed fleetcfg is not available on PATH." >&2; return 1;
    }
    [[ $resolved -ef $installed && -x $installed ]] || {
        echo "PATH does not resolve fleetcfg to the installed executable." >&2; return 1;
    }
}

if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
    return
fi

[[ ${GITHUB_ACTIONS:-} == true && $EUID == 0 ]] || {
    echo "Requires root on a disposable CI runner." >&2; exit 1;
}
: "${VERSION:?}"
: "${COMMIT:?}"
: "${GOARCH:?}"
package=$(realpath "${1:?Supply a DEB or RPM}")
archive=$(realpath "${2:?Supply the matching tar.gz}")
[[ ! -e /usr/bin/fleetcfgd && ! -e /usr/bin/fleetcfg && ! -e /etc/fleetcfgd && ! -e /var/lib/fleetcfgd ]] || {
    echo "Refusing to modify an existing fleetcfgd installation or operator data." >&2; exit 1;
}
installed=false
cleanup() {
    if [[ $installed == true ]]; then
        if [[ $package == *.deb ]]; then dpkg --remove fleetcfgd; else rpm -e fleetcfgd; fi
    fi
}
trap cleanup EXIT
if [[ $package == *.deb ]]; then
    dpkg --install "$package"
    installed=true
    service=none
    if [[ -d /run/systemd/system ]]; then
        service=systemd
        systemctl is-active --quiet fleetcfgd.service && exit 1
    fi
    systemctl is-enabled --quiet fleetcfgd.service && exit 1
else
    rpm --install "$package"
    installed=true
    service=none
fi
verify_cli_on_path /usr/bin/fleetcfg
[[ ! -e /usr/lib/systemd/system/fleetcfg.service ]]
python3 packaging/verify-installed.py --binary /usr/bin/fleetcfgd --archive "$archive" \
    --root /var/lib/fleetcfgd --config /etc/fleetcfgd/config.json \
    --version "$VERSION" --commit "$COMMIT" --service "$service"
if [[ $package == *.deb ]]; then
    dpkg --purge fleetcfgd
else
    rpm -e fleetcfgd
fi
installed=false
[[ ! -e /usr/bin/fleetcfgd && ! -e /usr/bin/fleetcfg && ! -e /usr/lib/systemd/system/fleetcfgd.service ]]
[[ -f /var/lib/fleetcfgd/registry.db && -f /etc/fleetcfgd/config.json && -d /var/lib/fleetcfgd/reports ]]
[[ -n $(find /var/lib/fleetcfgd/reports -type f -print -quit) ]]
echo "Uninstall preserves operator data."
