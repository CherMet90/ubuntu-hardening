# Ubuntu Hardening Script

Минималистичный скрипт для первоначальной настройки безопасности
Ubuntu/Debian. Проверяет текущее состояние и донастраивает только
недостающее — **идемпотентный запуск без побочных эффектов**.

---

## Что делает скрипт

1. **Автоматические security updates** (unattended‑upgrades)  
   — устанавливает пакет, настраивает `20auto-upgrades`,  
   — в `50unattended-upgrades` оставляет активным только `-security` канал.

2. **Глобальное ограничение размера логов Docker**  
   — записывает в `/etc/docker/daemon.json` лимиты  
     (10 МБ на файл, 5 файлов, сжатие, уровень `warn`),  
   — при наличии запущенных контейнеров **не перезапускает Docker**,  
     а выводит команду для ручного перезапуска.

3. **Ограничение размера journald**  
   — `SystemMaxUse=200M`, `RuntimeMaxUse=100M`, `SystemKeepFree=1G`, `MaxFileSec=7day`  
   — применяется через drop-in в `/etc/systemd/journald.conf.d/limits.conf`.

4. **Безопасная ротация syslog/auth.log/kern.log и др.**  
   — `daily`, `rotate 7`, `maxsize 20M`, `compress`, `delaycompress`  
   — записывается в `/etc/logrotate.d/rsyslog`.

5. **Перевод logrotate.timer на hourly-проверку**  
   — override для `logrotate.timer`: `OnCalendar=hourly`, `AccuracySec=1m`  
   — drop-in в `/etc/systemd/system/logrotate.timer.d/override.conf`.

---

## Требования

| Компонент | Статус |
|-----------|--------|
| Ubuntu / Debian | ✅ обязательно |
| Python 3 | ✅ предустановлен |
| Docker | 🟡 опционально (если нет — пропускает) |

---

## Быстрый запуск

### Вариант А — клонирование во временную папку (рекомендую)

```bash
git clone https://github.com/CherMet90/ubuntu-hardening.git /tmp/ubuntu-hardening
cd /tmp/ubuntu-hardening
sudo chmod +x /tmp/ubuntu-hardening/harden-ubuntu.sh
sudo ./harden-ubuntu.sh
```

### Вариант Б — curl (без сохранения)

```bash
curl -sSL https://raw.githubusercontent.com/CherMet90/ubuntu-hardening/main/harden-ubuntu.sh | sudo bash
```

> **⚠️** Перед запуском через `curl | bash` всегда стоит просмотреть скрипт.

---

## Пример вывода

```
=== Автоматические обновления безопасности ===
[CHECK] unattended-upgrades уже установлен.
[CHECK] 20auto-upgrades содержит корректные периодичности.
[CHECK] Основной репозиторий (all) уже закомментирован.
[CHECK] Security-репозиторий активен.

=== Глобальное ограничение логов Docker ===
[CHECK] Docker CLI обнаружен.
[FIX]  Обновляем /etc/docker/daemon.json...
[CHECK] Обнаружены запущенные контейнеры. Перезапустите Docker вручную, когда будет удобно:
  sudo systemctl restart docker

=== Ограничение размера journald ===
[FIX]  Настраиваем journald limits...

=== Безопасная ротация rsyslog ===
[FIX]  Настраиваем rsyslog logrotate policy...

=== Перевод logrotate на hourly ===
[FIX]  Настраиваем logrotate hourly timer...

=== Готово ===
```

---

## Безопасность

- Скрипт **никогда не перезапускает Docker**, если обнаружены  
  запущенные контейнеры — только предупреждает.
- Все изменения в `daemon.json` делаются через **слияние**  
  (не заменяют существующие ключи, если те не конфликтуют).
- В файле `50unattended-upgrades` блокируются обновления  
  всех пакетов, кроме security.
- Конфигурационные файлы пишутся только при реальных изменениях  
  (`write_if_changed`) — идемпотентный запуск безопасен.
- Сервисы (`systemd-journald`, `logrotate.timer`) перезапускаются  
  только если их конфигурация действительно изменилась.