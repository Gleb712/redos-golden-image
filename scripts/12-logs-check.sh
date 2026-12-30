#!/bin/bash
# Этап 12. Проверка истории команд, journald и logrotate.

source "$(dirname "${BASH_SOURCE[0]}")/lib/check.sh" || exit 2
require_root
export LC_ALL=C

bashrc="/etc/bashrc"
journald="/etc/systemd/journald.conf"
rsyslog="/etc/logrotate.d/rsyslog"

section "История команд Bash"

check "Синтаксис /etc/bashrc корректен" bash -n "$bashrc"

check "Формат даты и времени истории" \
    grep -Fxq "export HISTTIMEFORMAT='%Y-%m-%d %H:%M:%S '" "$bashrc"

check "HISTSIZE равен 50000" \
    grep -Fxq 'export HISTSIZE=50000' "$bashrc"

check "HISTFILESIZE равен 50000" \
    grep -Fxq 'export HISTFILESIZE=50000' "$bashrc"

check "HISTCONTROL установлен в ignoreboth" \
    grep -Fxq 'export HISTCONTROL=ignoreboth' "$bashrc"

check "HISTIGNORE настроен" \
    grep -Fxq 'export HISTIGNORE="ls:ps:history"' "$bashrc"

check "PROMPT_COMMAND содержит history -a" \
    grep -Eq '^[[:space:]]*PROMPT_COMMAND=.*history -a' "$bashrc"

for option in histappend cdspell checkwinsize; do
    check "Включен параметр $option" \
        grep -Eq "^[[:space:]]*shopt -s $option[[:space:]]*$" "$bashrc"
done

section "Системный журнал journald"

check "Служба systemd-journald активна" \
    systemctl is-active --quiet systemd-journald

check "SystemMaxUse равен 50M" \
    grep -Eq '^[[:space:]]*SystemMaxUse[[:space:]]*=[[:space:]]*50M[[:space:]]*$' "$journald"

check "SystemMaxFileSize равен 12M" \
    grep -Eq '^[[:space:]]*SystemMaxFileSize[[:space:]]*=[[:space:]]*12M[[:space:]]*$' "$journald"

journalctl --disk-usage

section "Пакеты и службы ротации журналов"

check "Пакет logrotate установлен" rpm -q logrotate
check "Пакет rsyslog установлен" rpm -q rsyslog

check "Служба rsyslog активна" \
    systemctl is-active --quiet rsyslog

check "Таймер logrotate активен" \
    systemctl is-active --quiet logrotate.timer

check "Таймер logrotate включен в автозагрузку" \
    systemctl is-enabled --quiet logrotate.timer

section "Конфигурация logrotate"

check "Файл конфигурации rsyslog существует" \
    test -f "$rsyslog"

check "Конфигурация logrotate корректна" \
    logrotate -d /etc/logrotate.conf

for parameter in "rotate 10" daily delaycompress compress missingok; do
    check "Параметр $parameter" \
        grep -Eq "^[[:space:]]*$parameter[[:space:]]*$" "$rsyslog"
done

check "Настроена отправка HUP службе rsyslog" \
    grep -Eq '^[[:space:]]*/usr/bin/systemctl kill -s HUP rsyslog\.service' "$rsyslog"

section "Журналы и отсутствие дублирования"

logs=(
    /var/log/cron
    /var/log/maillog
    /var/log/messages
    /var/log/secure
    /var/log/spooler
    /var/log/auth.log
    /var/log/user.log
    /var/log/debug
    /var/log/dnf.log
)

for log in "${logs[@]}"; do
    count=$(awk -v path="$log" '
        /^[[:space:]]*#/ { next }
        {
            for (i = 1; i <= NF; i++) {
                if ($i == path) count++
            }
        }
        END { print count + 0 }
    ' /etc/logrotate.d/*)

    check_eq "Количество записей $log" "1" "$count"
done

summary
