#!/bin/bash
# Этап 11. Проверка настроек DNS и системного хранилища CA.

source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
require_root
export LC_ALL=C

device="${1:-ens192}"
expected_dns="10.0.1.10,10.0.1.20"
expected_domain="uvm-group.com"
ca_bundle="/etc/pki/tls/certs/ca-bundle.crt"
anchors="/etc/pki/ca-trust/source/anchors"

section "Профиль NetworkManager"
profile=$(nmcli -g GENERAL.CONNECTION device show "$device" 2>/dev/null)
if [[ -z $profile || $profile == -- ]]; then
    fail "На интерфейсе $device нет активного профиля NetworkManager"
else
    pass "Активный профиль $device: $profile"
    check_eq "Настройка IPv4" "auto" \
        "$(nmcli -g ipv4.method connection show "$profile")"
    check_eq "DNS от DHCP игнорируется" "yes" \
        "$(nmcli -g ipv4.ignore-auto-dns connection show "$profile")"
    check_eq "DNS-серверы профиля" "$expected_dns" \
        "$(nmcli -g ipv4.dns connection show "$profile")"
    check_eq "Поисковый домен профиля" "$expected_domain" \
        "$(nmcli -g ipv4.dns-search connection show "$profile")"
fi

section "Действующая конфигурация DNS"
active_dns=$(awk '$1 == "nameserver" { print $2 }' /etc/resolv.conf | paste -sd ',' -)
active_domain=$(awk '
    $1 == "search" {
        $1 = ""
        sub(/^[[:space:]]+/, "")
        print
        exit
    }
' /etc/resolv.conf)

check_eq "DNS-серверы в resolv.conf" "$expected_dns" "$active_dns"
check_eq "Поисковый домен в resolv.conf" "$expected_domain" "$active_domain"

section "Системное хранилище CA"
check "Системный набор сертификатов доступен" test -s "$ca_bundle"
for name in AD-CA-01_oao_rzd.crt GVC_IPA_RZD.crt; do
    certificate="$anchors/$name"
    if [[ -f $certificate ]]; then
        check "$name проверяется через системный набор CA" \
            openssl verify -CAfile "$ca_bundle" "$certificate"
    else
        printf 'CA %s отсутствует, установка по п. 2.6 при необходимости.\n' "$name"
    fi
done

section "Диагностика разрешения имен"
if command -v dig >/dev/null 2>&1; then
    for host in repo.red-soft.ru inf.uvm-group.com uv-sp-ksc-02.uvm-group.com; do
        printf '\n%s\n' "$host"
        dig "$host" A +time=2 +tries=1 +noall +comments +answer
    done
else
    printf 'Утилита dig отсутствует.\n'
fi

summary
