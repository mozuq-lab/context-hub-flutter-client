#!/bin/bash
# 配布するAPKそのものを検証する。標準出力は公開証明書のSHA-256だけにし、名義や鍵の情報は出さない。
set -euo pipefail
export LC_ALL=C

fail() {
  echo 'Androidの署名を確認できません。APKの署名と公開証明書のSHA-256を確認してください。' >&2
  exit 1
}

[[ $# == 2 && -s "$1" ]] || fail
expected=$2
[[ "$expected" == test || "$expected" =~ ^[0-9a-f]{64}$ ]] || fail
report=$(apksigner verify --print-certs "$1" 2>/dev/null) || fail

# apksignerの版によって署名者番号または署名方式が付く。
# 方式ごとに同じ証明書が並ぶ場合だけ許し、複数の署名者や未知の表示を読み飛ばさない。
pattern='^(Signer #1|V[1-4](\.1)? Signer):? certificate SHA-256 digest: ([0-9A-Fa-f]{64})$'
digest=
seen='|'
while IFS= read -r line; do
  [[ "$line" == *'certificate SHA-256 digest:'* ]] || continue
  [[ "$line" =~ $pattern ]] || fail
  signer=${BASH_REMATCH[1]}
  current=$(printf '%s' "${BASH_REMATCH[3]}" | tr 'A-F' 'a-f')
  [[ "$seen" != *"|$signer|"* && ( -z "$digest" || "$current" == "$digest" ) ]] || fail
  seen+="$signer|"
  digest=$current
done <<< "$report"
[[ -n "$digest" && ( "$expected" == test || "$digest" == "$expected" ) ]] || fail
printf '%s\n' "$digest"
