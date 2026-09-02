# Патч KeyExchange для официального rustdesk-server (hbbs)

Патч добавляет в **официальный** `rustdesk-server` поддержку шифрованного
handshake `KeyExchange`, которого там нет. Без него клиент RustDesk 1.4.x,
вошедший в API-сервер (нужно для адресной книги), не может подключаться:
`Failed to secure tcp: deadline has elapsed`. Это альтернатива стороннему
форку `lejianwen/rustdesk-server`: берётся чистый официальный исходник и
небольшой просматриваемый патч.

Целевая версия официального репозитория: **master / 1.1.17**
(патч сделан относительно него; на 1.1.16 может не накатиться из-за дрейфа).

## Что делает патч

Клиент при `secure_tcp` ждёт, что hbbs первым пришлёт `KeyExchange`
(подписанный ed25519-ключом сервера эфемерный Curve25519 pk), проверяет его,
выводит симметричный ключ и дальше шифрует rendezvous-сообщения. Патч
реализует серверную сторону в `src/rendezvous_server.rs`:

- эфемерная пара Curve25519 на старте (`Inner.secure_tcp_pk_b/sk_b`);
- `key_exchange_phase1` — hbbs шлёт подписанный эфемерный pk при TCP-подключении
  (только если задан `key`);
- обработка фазы 2 `KeyExchange` — вывод симметричного ключа
  (`Encrypt::decode` из hbb_common);
- обёртки `Sink` c `Option<Encrypt>`: шифрование исходящих и расшифровка
  входящих сообщений после handshake;
- состояние расшифровки хранится отдельно от `Sink`: при первом
  `PunchHoleRequest` sink перемещается в `tcp_punch` для отправки ответа,
  но повторные попытки проброса (повторные `PunchHoleRequest` по тому же
  TCP-соединению) должны продолжать расшифровываться. Без этого сервер
  закрывал соединение на второй попытке, и единственная потеря
  UDP-пакета до пира приводила к «Попробуйте позже» у клиента.

Используется уже существующий в hbb_common примитив `tcp::Encrypt` и тип
`KeyExchange` из `rendezvous.proto` — зависимости не добавляются. Если `key`
не настроен, handshake пропускается и поведение как раньше.

## Шаги сборки

> Сервер 192.168.88.28 не имеет выхода на GitHub, поэтому исходники
> скачиваются на машине с интернетом, а сборка образа может идти на сервере
> (ему доступен Docker Hub для базового образа `rust:alpine`).

### 1. Получить официальный исходник и накатить патч (на машине с интернетом)

```bash
git clone https://github.com/rustdesk/rustdesk-server.git
cd rustdesk-server
git checkout master          # или конкретный тег 1.1.x
git apply /path/to/hbbs-keyexchange.patch
# проверить, что применилось:
git diff --stat              # должно быть src/rendezvous_server.rs | +114/-16
```

Если `git apply` ругается (другой тег с дрейфом) — используйте
`git apply --3way` или `patch -p1 < hbbs-keyexchange.patch`.

### 2. Собрать образ

`Dockerfile` из этой папки положить в корень исходников (рядом с `Cargo.toml`)
и собрать:

```bash
cp /path/to/hbbs-keyexchange/Dockerfile .
docker build -t rustdesk-server-keyexchange:1.1.17 .
```

Сборка компилирует Rust (этап `rust:alpine`), поэтому первая сборка долгая
(~10–20 мин) и требует CPU/RAM. Итог — статические `hbbs`/`hbbr`.

> Альтернатива без Docker на машине сборки: поставить Rust-тулчейн и
> `cargo build --release --all-features`, затем собрать образ из готовых
> бинарников (см. ниже «Образ из готовых бинарников»).

### 3. Перенести образ на сервер и использовать

На машине сборки:
```bash
docker save rustdesk-server-keyexchange:1.1.17 -o rdserver-kxe.tar
scp rdserver-kxe.tar root@192.168.88.28:/opt/rustdesk/
```
На сервере:
```bash
docker load -i /opt/rustdesk/rdserver-kxe.tar
```
В `/opt/rustdesk/rustdesk-server/docker-compose.yml` заменить образ
`rustdesk/rustdesk-server:latest` на `rustdesk-server-keyexchange:1.1.17`
у `hbbs` и `hbbr`, затем `docker compose up -d`.

### Образ из готовых бинарников (если собирали cargo напрямую)

```dockerfile
FROM scratch
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
COPY hbbs /usr/bin/hbbs
COPY hbbr /usr/bin/hbbr
WORKDIR /root
```
```bash
chmod +x hbbs hbbr
docker build -t rustdesk-server-keyexchange:1.1.17 .
```

## Проверка handshake (без клиента)

После запуска hbbs с настроенным `key` — подключиться к 21116 и убедиться,
что сервер сразу шлёт байты (это и есть `KeyExchange`):
```bash
python3 - <<'EOF'
import socket
s = socket.create_connection(('127.0.0.1', 21116), timeout=5); s.settimeout(6)
try:
    d = s.recv(1024); print('KeyExchange OK, байт:', len(d))
except socket.timeout:
    print('ТАЙМАУТ: KeyExchange не активен')
s.close()
EOF
```
Ожидается ~100+ байт (поле 25 `key_exchange`, внутри подписанный ключ 96 байт).

## Откат

Просто вернуть в compose образ `rustdesk/rustdesk-server:latest` и
`docker compose up -d`. Данные (`data/id_ed25519*`, `db_v2.sqlite3`) не
затрагиваются ни при замене, ни при откате.

## Статус верификации

Патч подготовлен по рабочей реализации (форк) и сверен с протоколом клиента
RustDesk 1.4.9 (`secure_tcp`, `KeyExchange`), но **требует проверочной
сборки** — см. примечание в основном отчёте. Перед боевой заменой собрать и
прогнать проверку handshake.
