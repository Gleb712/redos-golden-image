#!/bin/bash
# Этап 09: Zabbix Agent 2 и локальные ключи мониторинга.

source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
require_root

config=/etc/zabbix/zabbix_agent2.conf
uvm_config=/etc/zabbix/zabbix_agent2.d/plugins.d/uvm.conf

parameter() {
    awk -F= -v key="$1" '$1 == key { print $2 }' "$uvm_config"
}

has_local_ipv4() {
    ip -o -4 addr show | awk -v expected="$1" '
        { split($4, address, "/") }
        address[1] == expected { found = 1 }
        END { exit !found }
    '
}

agent_listens() {
    ss -Hltnp 'sport = :11050' | awk -v endpoint="$1:11050" '
        $4 == endpoint && /"zabbix_agent2"/ { found = 1 }
        END { exit !found }
    '
}

# Из результата -t извлекаем значение между разделителем | и последней ].
agent_value() {
    local key=$1 output line
    local result='^[[:space:]]+\[[dstu]\|(.*)\]$'

    output=$(timeout 10s sudo -u zabbix zabbix_agent2 -c "$config" -t "$key") || return 1
    line=${output##*$'\n'}
    [[ $line == "$key "* && ${line#"$key"} =~ $result ]] || return 1
    printf '%s\n' "${BASH_REMATCH[1]}"
}

check_number() {
    local key=$1 pattern=$2 value
    if value=$(agent_value "$key") && [[ $value =~ $pattern ]]; then
        pass "$key: $value"
    else
        fail "$key: агент не вернул ожидаемое число"
    fi
}

section "Пакеты и служба"
for package in zabbix-agent2 pcre smartmontools python3-simplejson \
    zabbix-agent2-plugin-postgresql python3-psycopg2; do
    check "Пакет $package установлен" rpm -q "$package"
done
check "Служба активна" systemctl is-active --quiet zabbix-agent2
check "Служба включена в автозагрузку" systemctl is-enabled --quiet zabbix-agent2

section "Агент и межсетевой экран"
listen_ip=$(parameter ListenIP)
check_eq "Сервер пассивных проверок" "10.0.1.34" "$(parameter Server)"
check_eq "Сервер активных проверок" "10.0.1.34" "$(parameter ServerActive)"
check_eq "Имя узла" "$(hostname)" "$(parameter Hostname)"
check_eq "Порт агента" "11050" "$(parameter ListenPort)"
check_eq "Размер журнала, МБ" "50" "$(parameter LogFileSize)"
check_eq "SourceIP совпадает с ListenIP" "$listen_ip" "$(parameter SourceIP)"
check "ListenIP назначен на ВМ" has_local_ipv4 "$listen_ip"
check "Агент слушает $listen_ip:11050" agent_listens "$listen_ip"
check_eq "Локальный ключ agent.ping" "1" "$(agent_value agent.ping)"

for mode in runtime permanent; do
    options=()
    if [[ $mode == permanent ]]; then
        options=(--permanent)
    fi
    check "$mode: адрес сервера в зоне zabbix-agent" \
        firewall-cmd "${options[@]}" --zone=zabbix-agent --query-source=10.0.1.34
    check "$mode: порт 11050/tcp разрешен в зоне zabbix-agent" \
        firewall-cmd "${options[@]}" --zone=zabbix-agent --query-port=11050/tcp
done

section "Сроки действия паролей"
check "Конфигурация sudoers корректна" visudo -c
for account in adminos neustroeved; do
    check "zabbix читает срок пароля $account без запроса пароля" \
        sudo -u zabbix sudo -n /usr/bin/chage -l "$account"
    check_number "chageUser[$account]" '^(-1|[0-9]+)$'
done

section "Дисковые метрики"
expected_disks=$(lsblk -dn -o NAME,TYPE | awk '$2 == "disk" { print $1 }' | LC_ALL=C sort)
if [[ -n $expected_disks ]] && discovery=$(agent_value custom.vfs.discover_disks) &&
    discovered_disks=$(python3 -c '
import json
import sys

devices = json.load(sys.stdin)
if any(device["{#DEVTYPE}"] != "disk" for device in devices):
    sys.exit(1)
for name in sorted(device["{#DEVNAME}"] for device in devices):
    print(name)
' <<< "$discovery"); then
    check_eq "Обнаруженные диски совпадают с lsblk" "$expected_disks" "$discovered_disks"

    while IFS= read -r disk; do
        for metric in read.ops read.merged read.sectors read.ms \
            write.ops write.merged write.sectors write.ms \
            io.active io.ms weight.io.ms; do
            check_number "custom.vfs.dev.$metric[$disk]" '^[0-9]+$'
        done
    done <<< "$expected_disks"
else
    fail "Не удалось проверить обнаружение дисков"
fi

printf '\nЗдесь проверяются локальные ключи. Опрос со стороны сервера Zabbix проверяется отдельно.\n'

summary
