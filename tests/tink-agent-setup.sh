#!/bin/bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../captain/flavors/common_debian/mkosi.extra/usr/local/bin/tink-agent-setup
source "$repo_dir/captain/flavors/common_debian/mkosi.extra/usr/local/bin/tink-agent-setup"

test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
certs_dir="$test_dir/certs.d"
INSECURE_REGISTRIES='legacy.example, http://registry.example:5000/ ,https://registry.example:5443,https://secure.example,https://[::1],http://[::1]:5001,http://default.example:80,https://default.example:443'
configure_insecure_registries "$certs_dir" > /dev/null

check_hosts() {
    local authority="$1" scheme="$2"
    local url="$scheme://$authority"
    diff -u <(
        printf 'server = "%s"\n\n[host."%s"]\n  capabilities = ["pull", "resolve", "push"]\n' "$url" "$url"
        if [[ "$scheme" == https ]]; then
            printf '  skip_verify = true\n'
        fi
    ) "$certs_dir/$authority/hosts.toml"
}

check_hosts registry.example:5000 http
check_hosts registry.example:5443 https
check_hosts legacy.example http
check_hosts secure.example https
check_hosts '[::1]' https
check_hosts '[::1]:5001' http
check_hosts default.example:80 http
check_hosts default.example:443 https
test ! -d "$certs_dir/registry.example"

nerdctl() {
    case "$1" in
        images) return 0 ;;
        login)
            printf '%s\n' "$*" >> "$test_dir/commands"
            cat > "$test_dir/password"
            ;;
        pull) printf '%s\n' "$*" >> "$test_dir/commands" ;;
        *) return 1 ;;
    esac
}

check_pull() {
    local authority="$1"
    : > "$test_dir/commands"
    pull_image > /dev/null
    diff -u <(printf 'login %s -u test-user --password-stdin\npull -q %s\n' "$authority" "$TINK_IMAGE") \
        "$test_dir/commands"
    diff -u <(printf '%s' "$REGISTRY_PASSWORD") "$test_dir/password"
}

REGISTRY_USERNAME=test-user
REGISTRY_PASSWORD=test-password
DOCKER_REGISTRY=registry.example:5000
TINK_IMAGE=registry.example:5000/tink-agent:latest
check_pull registry.example:5000
unset DOCKER_REGISTRY
TINK_IMAGE=registry.example:5443/tink-agent:latest
check_pull registry.example:5443
TINK_IMAGE='[::1]:5001/tink-agent:latest'
check_pull '[::1]:5001'
DOCKER_REGISTRY=docker.io
TINK_IMAGE=tink-agent:latest
check_pull docker.io
unset DOCKER_REGISTRY

check_skipped_login() {
    : > "$test_dir/commands"
    registry_login > "$test_dir/log"
    test ! -s "$test_dir/commands"
    grep -Fq "$1" "$test_dir/log"
}

for TINK_IMAGE in tink-agent:latest example/tink-agent:latest; do
    check_skipped_login 'qualify tink_worker_image with a registry'
done
unset REGISTRY_USERNAME
check_skipped_login 'both registry_username and registry_password are required'
unset REGISTRY_PASSWORD
REGISTRY_USERNAME=test-user
check_skipped_login 'both registry_username and registry_password are required'

printf 'tink-agent registry setup tests passed\n'
