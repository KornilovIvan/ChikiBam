#!/bin/bash
#
# Создаёт локальный самоподписанный сертификат подписи кода «ChikiBam Dev»
# в связке ключей login (без Apple Developer ID, без Xcode, без диалогов).
#
# Зачем: ad-hoc подпись (`codesign -s -`) даёт designated requirement по cdhash,
# который меняется после каждой пересборки, — macOS считает сборку новым
# приложением и сбрасывает разрешения TCC (Screen & System Audio Recording,
# микрофон). Сертификат даёт стабильный DR
#   identifier "com.chikibam.app" and certificate root = H"…"
# поэтому разрешение выдаётся один раз и переживает пересборки.
#
# Скрипт идемпотентный: если identity «ChikiBam Dev» уже есть — ничего не делает.
#
set -euo pipefail

IDENTITY="ChikiBam Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  echo "==> Сертификат «${IDENTITY}» уже есть в связке ключей"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/ext.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = ChikiBam Dev
O = ChikiBam Local
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -days 3650 -config "$TMP/ext.cnf" >/dev/null 2>&1

# p12 в legacy-формате (3DES/SHA1): `security import` из macOS не понимает
# современный PBES2/AES из OpenSSL 3.
openssl pkcs12 -export \
  -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" \
  -passout pass:chikibam \
  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 >/dev/null 2>&1

# -T /usr/bin/codesign: разрешаем codesign пользоваться ключом без диалогов.
security import "$TMP/id.p12" -k "$KEYCHAIN" -P chikibam \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  echo "==> Создан сертификат «${IDENTITY}» (самоподписанный, 10 лет)"
  echo "    Подпись идёт с hardened runtime; цепочка не доверенная — это нормально:"
  echo "    codesign --verify проходит, а TCC привязывается к сертификату, не к cdhash."
else
  echo "make-signing-cert.sh: не удалось создать identity «${IDENTITY}»" >&2
  exit 1
fi
