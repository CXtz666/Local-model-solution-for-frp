#!/usr/bin/env bash
# make-ca-and-cert.sh — 生成自己的 CA，并签一张服务端证书（方案 B 用）
#
# 用途：把 TLS 从 Sakura 手里拿回来。用这张证书在你自己的反向代理上终止 TLS，
#       客户端只需信任 ca.crt（universal 信任锚），而不是某张具体叶子证书。
#
# 用法：
#   ./make-ca-and-cert.sh <公共域名> [额外SAN域名,IP...]
# 例：
#   ./make-ca-and-cert.sh yd.frp-bar.com 127.0.0.1
#
# 产出（当前目录）：ca.key ca.crt server.key server.csr server.crt fullchain.pem
set -euo pipefail

DOMAIN="${1:?用法: ./make-ca-and-cert.sh <公共域名> [额外SAN...]}"
shift || true
EXTRA_SAN=("$@")

OUT="$(pwd)/local-model-ca"
mkdir -p "$OUT"
cd "$OUT"

echo "==> 生成 CA（RSA 2048，有效期 10 年）"
openssl genrsa -out ca.key 2048
openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 \
  -subj "/CN=Local Model Root CA" -addext "basicConstraints=critical,CA:TRUE" \
  -out ca.crt

echo "==> 生成服务端私钥 + CSR（RSA 2048）"
openssl genrsa -out server.key 2048
openssl req -new -key server.key -subj "/CN=${DOMAIN}" -out server.csr

echo "==> 签服务端证书（含 SAN，有效期 825 天，兼容主流客户端上限）"
# 组装 SAN 列表
SAN="DNS:${DOMAIN}"
for s in "${EXTRA_SAN[@]}"; do
  case "$s" in
    *[0-9]*.*.*.*) SAN="${SAN},IP:${s}" ;;   # 看起来像 IP
    *)             SAN="${SAN},DNS:${s}" ;;  # 否则当域名
  esac
done

cat > san.cnf <<EOF
[req]
distinguished_name = req
[ext]
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = ${SAN}
EOF

openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out server.crt -days 825 -sha256 -extfile san.cnf -extensions ext

# fullchain = 服务端证书 + CA（给 nginx/Caddy 用）
cat server.crt ca.crt > fullchain.pem

echo ""
echo "完成，文件在：$OUT"
echo "  ca.crt        ← 装进每个客户端的信任库（这是关键）"
echo "  server.crt + server.key (或 fullchain.pem + server.key) ← 放到反向代理"
echo ""
echo "验证 SAN："
openssl x509 -in server.crt -noout -text | grep -A1 "Subject Alternative Name"
