#!/bin/bash
# Этап 10. Установка и локальная настройка Kaspersky.

source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
require_root
export LC_ALL=C

read_field() {
    awk -v label="$1" '
        {
            separator = index($0, ":")
            if (!separator) {
                next
            }

            name = substr($0, 1, separator - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            if (name == label) {
                value = substr($0, separator + 1)
                gsub(/^[[:space:]\047]+|[[:space:]\047]+$/, "", value)
                print value
                exit
            }
        }
    '
}

section "Пакеты и службы"
check_eq "Версия klnagent64" "16.3.0-1207" \
    "$(rpm -q --qf '%{VERSION}-%{RELEASE}' klnagent64 2>/dev/null)"
check_eq "Версия kesl" "12.5.0-1569" \
    "$(rpm -q --qf '%{VERSION}-%{RELEASE}' kesl 2>/dev/null)"

for service in klnagent64 kesl crond; do
    check "$service активен" systemctl is-active --quiet "$service"
done
check_eq "Режим SELinux" "Enforcing" "$(getenforce 2>/dev/null)"

section "Агент администрирования"
# klnagchk выводит локальные параметры до подключения к KSC.
agent_info=$(timeout 20s stdbuf -oL /opt/kaspersky/klnagent64/bin/klnagchk 2>/dev/null) || true
check_eq "Адрес KSC" "uv-sp-ksc-02.uvm-group.com" \
    "$(read_field 'Server address' <<< "$agent_info")"
check_eq "SSL включен" "1" "$(read_field 'Use SSL' <<< "$agent_info")"
check_eq "Порт сервера" "14000" "$(read_field 'Server ports' <<< "$agent_info")"
check_eq "Порт SSL" "13000" "$(read_field 'Server SSL ports' <<< "$agent_info")"
check_eq "Порт UDP" "15000" "$(read_field 'UDP ports' <<< "$agent_info")"

section "Антивирусные базы"
app_info=$(timeout 15s /opt/kaspersky/kesl/bin/kesl-control --app-info 2>/dev/null) || true
for label in 'Application databases are loaded' 'Application databases loaded' 'Базы приложения загружены'; do
    databases=$(read_field "$label" <<< "$app_info")
    [[ -n $databases ]] && break
done

case "$databases" in
    [Yy][Ee][Ss]|Да|да|ДА)
        pass "Антивирусные базы загружены: $databases"
        ;;
    "")
        fail "В выводе kesl-control отсутствует статус загрузки баз"
        ;;
    *)
        fail "Антивирусные базы не загружены: $databases"
        ;;
esac

section "Скрипт очистки и расписание"
cleanup_script=/usr/local/scripts/kesl_folder_clean.sh
check "Скрипт очистки исполняемый" test -x "$cleanup_script"
check "Синтаксис скрипта очистки корректен" sh -n "$cleanup_script"
cron_matches=$(awk -v script="$cleanup_script" '
    $1 == "59" && $2 == "23" && $3 == "*" && $4 == "*" &&
    $5 == "*" && $6 == "root" && $7 == script &&
    (NF == 7 || (NF == 8 && $8 == "--apply")) { count++ }
    END { print count + 0 }
' /etc/crontab)
check_eq "В crontab одна запись очистки на 23:59" "1" "$cron_matches"

printf '\nПодключение к KSC и активация KESL проверяются отдельно.\n'
summary
