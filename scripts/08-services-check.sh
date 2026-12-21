#!/bin/bash
# Этап 08: chrony, rsyslog и postfix.

source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
require_root

section "Пакеты и службы"
for package in chrony rsyslog postfix mailx; do
    check "Пакет $package установлен" rpm -q "$package"
done
for service in chronyd rsyslog postfix; do
    check "$service активен" systemctl is-active --quiet "$service"
    check "$service включен в автозагрузку" systemctl is-enabled --quiet "$service"
done

section "Chrony"
if chrony_config=$(chronyd -p); then
    pass "Конфигурация chrony читается"
    sources=$(awk '$1 ~ /^(server|pool|peer|refclock)$/ { $1 = $1; print }' <<< "$chrony_config")
    check_eq "Единственный источник времени" "server uv-sp-dc01.uvm-group.com iburst" "$sources"

    for setting in 'driftfile /var/lib/chrony/drift' 'rtcsync' 'makestep 10 3' \
        'stratumweight 0' 'keyfile /etc/chrony.keys' 'noclientlog' 'logchange 0.5' 'logdir /var/log/chrony'; do
        name=${setting%% *}
        actual=$(awk -v name="$name" '$1 == name { $1 = $1; print }' <<< "$chrony_config")
        check_eq "chrony: $name" "$setting" "$actual"
    done

    bind_addresses=$(awk '$1 == "bindcmdaddress" { print $2 }' <<< "$chrony_config" |
        LC_ALL=C sort | paste -sd ' ' -)
    check_eq "chrony: адреса управления" "127.0.0.1 ::1" "$bind_addresses"
else
    fail "Не удалось прочитать конфигурацию chrony"
fi

rsyslog_includes_before_messages() {
    awk '
        /^[[:space:]]*#/ { next }
        /^[[:space:]]*(include[[:space:]]*\(|\$IncludeConfig[[:space:]])/ &&
            index($0, "/etc/rsyslog.d/*.conf") { included = 1 }
        /\/var\/log\/messages([[:space:]"]|$)/ {
            found_log = 1
            exit !included
        }
        END { if (!found_log) exit 1 }
    ' "$1"
}

# Игнорируем отступы и переносы вне кавычек, но сохраняем текст сообщений.
rsyslog_rule() {
    sed '/^[[:space:]]*#/d' "$@" | awk -v RS='"' '
        NR % 2 { gsub(/[[:space:]]/, "") }
        { printf "%s%s", NR == 1 ? "" : "\"", $0 }
    '
}

section "rsyslog"
check "Конфигурация rsyslog корректна" rsyslogd -N1
check "Фильтры подключаются до записи в /var/log/messages" \
    rsyslog_includes_before_messages /etc/rsyslog.conf

session_rule='if ($programname == "systemd-logind" or $programname == "systemd") and (
    $msg contains "Starting Session" or $msg contains "Started Session" or
    $msg contains "Removed session" or $msg contains "New session" or
    $msg contains "Created slice" or $msg contains "Removed Slice" or
    $msg contains "Removed slice" or $msg contains "Starting user-"
) then stop'
audit_rule='if ($programname == "audit" or $programname == "audispd" or
    $programname == "tag_audit_log") then stop'

check_eq "Фильтр сообщений о сеансах" "$(rsyslog_rule <<< "$session_rule")" \
    "$(rsyslog_rule /etc/rsyslog.d/ignore-systemd-session-slice.conf)"
check_eq "Фильтр сообщений аудита" "$(rsyslog_rule <<< "$audit_rule")" \
    "$(rsyslog_rule /etc/rsyslog.d/ignore-systemd-auditd.conf)"

section "postfix"
check_eq "SMTP-шлюз" "[10.0.13.101]:25" "$(postconf -h relayhost)"
check_eq "Карта псевдонимов" "hash:/etc/aliases" "$(postconf -h alias_maps)"
check_eq "База для newaliases" "hash:/etc/aliases" "$(postconf -h alias_database)"
check_eq "Почта для root" "uvm-admins@uvm-group.com" \
    "$(postalias -q root hash:/etc/aliases)"

printf '\nСинхронизацию NTP и доставку через SMTP-шлюз проверяйте отдельно.\n'

summary
