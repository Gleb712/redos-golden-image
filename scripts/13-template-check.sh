#!/bin/bash
# Этап 13. Только чтение. Порядок аргументов clone см. в выводе before.
source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
export LC_ALL=C
set -o pipefail
mode=${1:-}
usage() {
    echo "Usage: $0 before | prepared | clone ID_HASH ED25519_FP ECDSA_FP RSA_FP" >&2
    exit 2
}
case "$mode" in
    before|prepared) [[ $# == 1 ]] || usage ;;
    clone)
        [[ $# == 5 && $2 =~ ^[0-9a-f]{64}$ ]] || usage
        for fp in "${@:3}"; do
            [[ $fp =~ ^SHA256:[a-zA-Z0-9+/]{43}$ ]] || usage
        done
        old_id=$2
        old_keys=("$3" "$4" "$5")
        ;;
    *) usage ;;
esac
require_root
mid=/etc/machine-id
dbus=/var/lib/dbus/machine-id
types=(ed25519 ecdsa rsa)

section "Этап 13 — $mode"
if [[ $mode == prepared ]]; then
    check "machine-id существует и пуст" test -f "$mid" -a ! -s "$mid"
    check "D-Bus использует /etc/machine-id" test -L "$dbus" -a "$dbus" -ef "$mid"
    if compgen -G '/etc/ssh/ssh_host_*' >/dev/null; then
        fail "Остались файлы серверных ключей SSH"
    else
        pass "Серверные ключи SSH удалены"
    fi
    for home in /root /home/adminos /home/neustroeved; do
        check "История Bash пуста или отсутствует в $home" test ! -s "$home/.bash_history"
    done
    for item in /home/adminos/uvm-stage11 /root/kesl-autoinstall.ini /root/stage12-backup /root/uvm-zabbix-before-ip-change.bak /var/opt/kesl-before-reinstall; do
        check "Убран рабочий объект $item" test ! -e "$item"
    done
    section "Размеры для ручной проверки, включая активные файлы"
    du -sh /tmp /var/tmp /var/cache/dnf /var/log
    summary
    exit $?
fi

check "Корректный machine-id" grep -Exq '[0-9a-f]{32}' "$mid"
id_hash=$(sha256sum "$mid" | cut -d' ' -f1)
if [[ $mode == clone ]]; then
    check "machine-id изменился" test -n "$id_hash" -a "$id_hash" != "$old_id"
    check "D-Bus использует новый machine-id" test -L "$dbus" -a "$dbus" -ef "$mid"
fi
keys=()
for i in "${!types[@]}"; do
    type=${types[i]}
    key=/etc/ssh/ssh_host_${type}_key
    if fp=$(ssh-keygen -E sha256 -lf "$key.pub" | awk '{print $2}') &&
       [[ $fp == SHA256:* ]] && [[ -s $key ]]; then
        pass "SSH $type — $fp"
        keys+=("$fp")
        if [[ $mode == clone ]]; then
            check "Новый ключ $type" test "$fp" != "${old_keys[i]}"
        fi
    else
        fail "Нет пары ключей $type или не читается открытый ключ"
    fi
done
if [[ $mode == before && $FAILED == 0 ]]; then
    echo "Сохраните строку на хосте для проверки клона:"
    echo "clone $id_hash ${keys[*]}"
fi

section "Службы и сеть"
check "Конфигурация SSH" /usr/sbin/sshd -t
for unit in sshd firewalld chronyd rsyslog postfix zabbix-agent2 klnagent64 kesl crond; do
    check "$unit активен" systemctl is-active --quiet "$unit"
done
check_eq "SELinux" Enforcing "$(getenforce)"
zabbix_listens() {
    ss -H -lntp 'sport = :11050' | grep -F 'zabbix_agent2' >/dev/null
}
check "Zabbix слушает порт 11050" zabbix_listens
ip -br -4 address
cat /etc/resolv.conf
if [[ $mode == clone ]]; then
    echo "Вход по SSH подтвердите снимком терминала на хосте."
fi
summary
