#!/usr/bin/env bash
set -euo pipefail

# ── 0. Преамбула ────────────────────────────────────────────────────────
if ! command -v apt-get &>/dev/null; then
  echo "Этот скрипт предназначен только для Ubuntu/Debian (apt)." >&2
  exit 1
fi

# Определяем кодовое имя дистрибутива
source /etc/os-release
distro_id="$ID"
distro_codename="$VERSION_CODENAME"

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

check_msg()  { echo -e "${GREEN}[CHECK]${NC} $*"; }
fix_msg()    { echo -e "${YELLOW}[FIX]${NC}  $*"; }
skip_msg()   { echo -e "${YELLOW}[SKIP]${NC} $*"; }
error_msg()  { echo -e "${RED}[ERROR]${NC} $*"; }

# Идемпотентная запись: пишет только если содержимое отличается
# Возвращает 0 если были изменения, 1 если уже так
write_if_changed() {
  local file="$1"
  local content="$2"
  local description="$3"

  if [ -f "$file" ] && [ "$(cat "$file")" = "$content" ]; then
    check_msg "$description уже настроен."
    return 1
  else
    fix_msg "Настраиваем $description..."
    echo "$content" > "$file"
    return 0
  fi
}

# ── 1. Автоматические security updates ──────────────────────────────────
echo ""
echo "=== Автоматические обновления безопасности ==="

# 1.1 Установка пакета unattended-upgrades
if dpkg -l unattended-upgrades &>/dev/null; then
  check_msg "unattended-upgrades уже установлен."
else
  fix_msg "Устанавливаем unattended-upgrades..."
  apt-get update -qq
  apt-get install -y unattended-upgrades
fi

# 1.2 Файл 20auto-upgrades
auto_upgrades_file="/etc/apt/apt.conf.d/20auto-upgrades"
needs_20fix="false"
if [ -f "$auto_upgrades_file" ]; then
  if grep -q 'APT::Periodic::Update-Package-Lists "1";' "$auto_upgrades_file" && \
     grep -q 'APT::Periodic::Unattended-Upgrade "1";' "$auto_upgrades_file"; then
    check_msg "20auto-upgrades содержит корректные периодичности."
  else
    needs_20fix="true"
  fi
else
  needs_20fix="true"
fi

if [ "$needs_20fix" = "true" ]; then
  fix_msg "Записываем корректные настройки в 20auto-upgrades..."
  cat > "$auto_upgrades_file" <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
fi

# 1.3 Файл 50unattended-upgrades – оставляем только -security
uu_file="/etc/apt/apt.conf.d/50unattended-upgrades"
if [ -f "$uu_file" ]; then
  # Проверяем, что строка с "${distro_id}:${distro_codename}"; (без -security) закомментирована
  # Типичная строка: "${distro_id}:${distro_codename}";
  main_repo_line='\$\{distro_id\}:\$\{distro_codename\}"\;[[:space:]]*$'
  if grep -qP "^\s*//.*${main_repo_line}" "$uu_file" || grep -qP "^\s*#.*${main_repo_line}" "$uu_file"; then
    check_msg "Основной репозиторий (all) уже закомментирован."
  else
    # Комментируем строку, если она активна
    if grep -qP "^\s*\"${main_repo_line}" "$uu_file"; then
      fix_msg "Комментируем основной репозиторий в 50unattended-upgrades..."
      sed -i -E "s|^(\s*)(\"${main_repo_line})|\1// \2|" "$uu_file"
    else
      check_msg "Основной репозиторий не найден (возможно, уже настроен)."
    fi
  fi

  # Проверяем, что секция с security активна
  # Ищем строку типа: "${distro_id}:${distro_codename}-security";
  sec_repo_line='\$\{distro_id\}:\$\{distro_codename\}-security"\;'
  if grep -qP "^\s*\"${sec_repo_line}" "$uu_file"; then
    check_msg "Security-репозиторий активен."
  else
    # Возможно, закомментирован – раскомментируем
    if grep -qP "^\s*//.*${sec_repo_line}" "$uu_file"; then
      fix_msg "Раскомментируем security-репозиторий..."
      sed -i -E "s|^(\s*)// (\"${sec_repo_line})|\1\2|" "$uu_file"
    else
      # Не нашли – возможно, надо добавить? Оставим предупреждение
      check_msg "Security-репозиторий не найден – возможно, требуется ручная настройка."
    fi
  fi
else
  error_msg "$uu_file не найден! Пакет unattended-upgrades установлен некорректно."
fi

# ── 2. Лимитирование логов Docker ──────────────────────────────────────
echo ""
echo "=== Глобальное ограничение логов Docker ==="

if command -v docker &>/dev/null; then
  check_msg "Docker CLI обнаружен."
else
  skip_msg "Docker не установлен – пропускаем настройку логов."
fi

daemon_json="/etc/docker/daemon.json"
needs_restart="false"

# Считываем текущий JSON (или создаём пустой объект)
current_json="{}"
if [ -f "$daemon_json" ]; then
  current_json=$(cat "$daemon_json")
fi

# Используем Python для слияния настроек
merged_json=$(python3 -c "
import json, sys
cfg = json.loads(sys.argv[1])

cfg['log-driver'] = 'json-file'

opts = cfg.get('log-opts', {})
if not isinstance(opts, dict):
    opts = {}
opts['max-size'] = '10m'
opts['max-file'] = '5'
opts['compress'] = 'true'
cfg['log-opts'] = opts

cfg['log-level'] = 'warn'

print(json.dumps(cfg, indent=2))
" "$current_json")

# Сравниваем и записываем
if [ "$current_json" != "$merged_json" ]; then
  fix_msg "Обновляем $daemon_json..."

  # Проверяем, есть ли запущенные контейнеры
  running_containers=$(docker ps -q 2>/dev/null || true)

  echo "$merged_json" > "$daemon_json"

  if [ -n "$running_containers" ]; then
    check_msg "Обнаружены запущенные контейнеры. Перезапустите Docker вручную, когда будет удобно:"
    echo "  sudo systemctl restart docker"
  else
    fix_msg "Запущенных контейнеров нет. Перезапускаем Docker..."
    systemctl restart docker
    check_msg "Docker перезапущен с новыми настройками логов."
  fi
else
  check_msg "$daemon_json уже содержит все необходимые параметры."
fi

# ── 3. Journald limits ─────────────────────────────────────────────────
echo ""
echo "=== Ограничение размера journald ==="

configure_journald_limits() {
  local dir="/etc/systemd/journald.conf.d"
  local file="$dir/limits.conf"
  mkdir -p "$dir"

  local content='[Journal]
SystemMaxUse=200M
RuntimeMaxUse=100M
SystemKeepFree=1G
MaxFileSec=7day'

  if write_if_changed "$file" "$content" "journald limits"; then
    systemctl restart systemd-journald
  fi
}

configure_rsyslog_logrotate() {
  local file="/etc/logrotate.d/rsyslog"

  local content='/var/log/syslog
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/cron.log
{
        rotate 7
        daily
        maxsize 20M
        missingok
        notifempty
        compress
        delaycompress
        sharedscripts
        postrotate
                /usr/lib/rsyslog/rsyslog-rotate
        endscript
}'

  write_if_changed "$file" "$content" "rsyslog logrotate policy"
}

configure_logrotate_timer() {
  local dir="/etc/systemd/system/logrotate.timer.d"
  local file="$dir/override.conf"
  mkdir -p "$dir"

  local content='[Timer]
OnCalendar=
OnCalendar=hourly
AccuracySec=1m
RandomizedDelaySec=0
Persistent=true'

  if write_if_changed "$file" "$content" "logrotate hourly timer"; then
    systemctl daemon-reload
    systemctl restart logrotate.timer
  fi
}

configure_journald_limits

# ── 4. Rsyslog logrotate ───────────────────────────────────────────────
echo ""
echo "=== Безопасная ротация rsyslog ==="
configure_rsyslog_logrotate

# ── 5. Logrotate timer → hourly ───────────────────────────────────────
echo ""
echo "=== Перевод logrotate на hourly ==="
configure_logrotate_timer

echo ""
echo "=== Готово ==="