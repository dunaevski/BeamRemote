#!/bin/bash
set -eu
cd "$(dirname "$0")"
if test -s client.p12 && test -s client.der; then exit 0; fi
umask 077
dir=$(mktemp -d)
trap 'rm -f "$dir/key.pem" "$dir/cert.pem"; rmdir "$dir"' EXIT
openssl req -new -x509 -nodes -newkey rsa:2048 -days 3650 -subj '/CN=Beam' -keyout "$dir/key.pem" -out "$dir/cert.pem"
openssl x509 -in "$dir/cert.pem" -outform DER -out client.der
openssl pkcs12 -export -in "$dir/cert.pem" -inkey "$dir/key.pem" -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -passout pass:Beam-local -out client.p12
