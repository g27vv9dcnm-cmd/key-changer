#!/bin/bash
# この Mac の中だけで、YouTube などの名前を自分自身に向け、にせのサイト(fake-site.py)を動かす。
# 証明書は、この場で作り、このシミュレーター($UDID)だけに信じさせる。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOSTS=(m.youtube.com www.youtube.com accounts.google.com www.google.com media.test blog.test)
cd "$RUNNER_TEMP"
printf '[req]\ndistinguished_name=name\nx509_extensions=ca\nprompt=no\n[name]\nCN=KeyChanger Test CA\n[ca]\nbasicConstraints=critical,CA:TRUE\n' > ca.cnf
openssl req -x509 -newkey rsa:2048 -nodes -config ca.cnf -keyout ca.key -out ca.pem -days 30
openssl req -newkey rsa:2048 -nodes -keyout site.key -out site.csr -subj "/CN=${HOSTS[0]}"
printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$(printf ',DNS:%s' "${HOSTS[@]}" | cut -c2-)" > site.ext
openssl x509 -req -in site.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out site.pem -days 30 -extfile site.ext
echo "127.0.0.1 ${HOSTS[*]}" | sudo tee -a /etc/hosts
xcrun simctl keychain "$UDID" add-root-cert ca.pem
sudo nohup python3 "$HERE/fake-site.py" "$PWD/site.pem" "$PWD/site.key" > site.log 2>&1 &
for url in "https://m.youtube.com/watch?v=AAAAAAAAAAA" https://media.test/media/head.mp4 https://blog.test/; do
  curl -s --retry 60 --retry-delay 1 --retry-connrefused --cacert ca.pem -o /dev/null -w "%{http_code} %{remote_ip} $url\n" "$url"
done
