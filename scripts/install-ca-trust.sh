#!/usr/bin/env bash
# install-ca-trust.sh — 把 CA 根证书装进主流运行时的信任库
#
# 用法：
#   ./install-ca-trust.sh <ca.crt 路径>
# 例：
#   ./install-ca-trust.sh ~/local-model-ca/ca.crt
#
# 覆盖：系统信任库（Debian/Ubuntu/Alpine）+ 打印各运行时的环境变量/命令。
# 幂等：重复运行安全。

set -euo pipefail

CA="${1:?用法: ./install-ca-trust.sh <ca.crt 路径>}"
CA_ABS="$(realpath "$CA")"
[ -f "$CA_ABS" ] || { echo "找不到 $CA_ABS"; exit 1; }

echo "==> CA 路径：$CA_ABS"
echo ""

# ---------- 1) 系统信任库（覆盖 curl / wget / python-ssl / 大多数工具） ----------
if command -v update-ca-certificates >/dev/null 2>&1; then
  # Debian / Ubuntu
  sudo mkdir -p /usr/local/share/ca-certificates
  sudo cp "$CA_ABS" /usr/local/share/ca-certificates/local-model-ca.crt
  sudo update-ca-certificates
  echo "    [系统] 已加入 /etc/ssl/certs（update-ca-certificates 完成）"
elif command -v update-ca-ca-certificates >/dev/null 2>&1 || command -v apk >/dev/null 2>&1; then
  # Alpine
  sudo cp "$CA_ABS" /usr/local/share/ca-certificates/local-model-ca.crt
  sudo update-ca-ca-certificates 2>/dev/null || sudo update-ca-certificates
  echo "    [系统] Alpine 信任库已更新"
else
  echo "    [系统] 未识别的发行版，请手动把 ca.crt 放进系统信任库"
fi

echo ""
echo "==> 各运行时还需要单独信任 CA（系统库管不到它们）："
echo ""
echo "  --- Node.js（默认不读系统库！）---"
echo "  方式一（推荐，临时）：  export NODE_EXTRA_CA_CERTS=$CA_ABS"
echo "  方式二（持久，dsh-go 用的就是这种）："
echo "    把 node 换成包装器，启动时注入 NODE_EXTRA_CA_CERTS。"
echo ""
echo "  --- Python（requests / httpx / urllib）---"
echo "  export REQUESTS_CA_BUNDLE=$CA_ABS"
echo "  export SSL_CERT_FILE=$CA_ABS"
echo "  （或：python -m certifi 拿到 certifi 路径，把 CA 追加进去）"
echo ""
echo "  --- Go（net/http）---"
echo "  export SSL_CERT_FILE=$CA_ABS"
echo ""
echo "  --- curl ---"
echo "  export CURL_CA_BUNDLE=$CA_ABS"
echo "  （或每次加 --cacert $CA_ABS）"
echo ""
echo "  --- Java（JDK 自带 cacerts）---"
echo "  sudo keytool -importcert -alias localmodel -file $CA_ABS \\"
echo "    -keystore \$JAVA_HOME/lib/security/cacerts -storepass changeit -noprompt"
echo ""
echo "  --- 浏览器 / 系统级 GUI 工具 ---"
echo "  把 ca.crt 双击导入「受信任的根证书颁发机构」（Windows/macOS），"
echo "  或加入 NSS 库（Firefox）：certutil -d sql:\$HOME/.pki/nssdb -A -t C -n 'LocalModel' -i $CA_ABS"
echo ""
echo "完成。把上面这些环境变量写进对应 Harness 的启动环境即可。"
