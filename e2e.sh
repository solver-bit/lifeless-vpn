#!/usr/bin/env bash
cd /home/solver/lifelessproto || exit 1

pkill -f "lifeless serve" || true
pkill -f "lifeless connect" || true
pkill -f "http.server 8080" || true
sleep 1

# 1. Локальный HTTP-сервер (имитация upstream)
python3 -m http.server 8080 --bind 127.0.0.1 > /dev/null 2>&1 &
HTTP_PID=$!
sleep 1

# 2. lifeless server
RUST_LOG=debug ./target/release/lifeless serve -c test/server.conf > server.log 2>&1 &
SERVER_PID=$!
sleep 1

# 3. lifeless client
RUST_LOG=debug ./target/release/lifeless connect -c test/client.conf > client.log 2>&1 &
CLIENT_PID=$!
sleep 2

echo "===== CURL TEST ====="
curl -v --noproxy '' -m 10 --socks5-hostname 127.0.0.1:1080 http://127.0.0.1:8080/
CURL_EXIT=$?

kill $HTTP_PID $SERVER_PID $CLIENT_PID 2>/dev/null || true
sleep 1

echo "===== SERVER LOG ====="
cat server.log
echo "===== CLIENT LOG ====="
cat client.log
echo "===== CURL EXIT CODE: $CURL_EXIT ====="
