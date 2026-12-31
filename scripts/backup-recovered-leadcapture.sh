#!/usr/bin/env bash
# Run on the owner's trusted Mac/Linux terminal, not in public CI.
# Read-only backup of the legacy app's public schema. No plaintext dump on disk.
set -euo pipefail
set +x
umask 077
for cmd in pg_dump pg_restore gpg curl awk sort; do
  command -v "$cmd" >/dev/null || { printf 'Instale %s antes de continuar.\n' "$cmd" >&2; exit 1; }
done
major="$(pg_dump --version | awk '{print $3}' | cut -d. -f1)"
[[ "$major" =~ ^[0-9]+$ ]] && (( major >= 17 )) || {
  printf 'Use PostgreSQL client 17 ou superior.\n' >&2; exit 1;
}
[[ -t 0 && -t 1 ]] || { printf 'Execute em um Terminal interativo.\n' >&2; exit 1; }
unset PGPASSWORD PGPASSFILE PGSERVICE PGSERVICEFILE
export PGHOST=aws-1-us-east-2.pooler.supabase.com
export PGPORT=5432 PGDATABASE=postgres PGUSER=postgres.pkgqdewqaonkzhzprpgq
export PGSSLMODE=verify-full PGCONNECT_TIMEOUT=10
export PGOPTIONS='-c default_transaction_read_only=on'
export GPG_TTY="$(tty)"
# Expected ordinary app tables, from verified catalog metadata on 2026-12-30.
# Refresh this fingerprint if schema changes; never waive coverage silently.
expected_count=259
expected_hash='65980c3f719768b35a868da2b136164584128c1fb21753104a69887e05e74ca9'
hash_file(){
  if command -v shasum >/dev/null; then shasum -a 256 "$1" | awk '{print $1}'
  else sha256sum "$1" | awk '{print $1}'; fi
}
if [[ "$(uname -s)" == Darwin ]]; then
  default_dest="$HOME/Library/Application Support/LeadCapture/Backups"
else
  default_dest="$HOME/.local/share/leadcapture/backups"
fi
dest="${1:-$default_dest}"
mkdir -p "$dest"; chmod 700 "$dest"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/leadcapture-backup.XXXXXXXX")"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
final="$dest/leadcapture-public-$stamp.dump.gpg"
partial="$final.partial"
[[ ! -e "$final" && ! -e "$partial" ]] || { rm -rf "$tmp"; printf 'Destino já existe.\n' >&2; exit 1; }
cleanup(){
  unset backup_key backup_confirm || true
  if command -v gpgconf >/dev/null; then gpgconf --homedir "$tmp/gnupg" --kill gpg-agent >/dev/null 2>&1 || true; fi
  rm -f "$partial"; rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -m 700 "$tmp/gnupg"
export PGSSLROOTCERT="$tmp/supabase-ca.crt"
curl -fsS --max-time 30 --proto '=https' 'https://supabase-downloads.s3-ap-southeast-1.amazonaws.com/prod/ssl/prod-ca-2021.crt' -o "$PGSSLROOTCERT"
printf 'Destino local: %s\nNão use uma pasta sincronizada ou compartilhada sem intenção explícita.\n' "$dest"
printf 'Crie uma frase-senha do backup (16+ caracteres) e guarde no gerenciador de senhas.\n'
read -r -s -p 'Frase-senha do backup: ' backup_key </dev/tty; printf '\n'
read -r -s -p 'Repita a frase-senha: ' backup_confirm </dev/tty; printf '\n'
[[ "${#backup_key}" -ge 16 && "$backup_key" == "$backup_confirm" ]] || { printf 'Frase-senha inválida ou diferente.\n' >&2; exit 1; }
unset backup_confirm
# Passphrase travels via a separate anonymous pipe, never argv, env, or file.
gpg_pipe(){
  gpg --homedir "$tmp/gnupg" --batch --yes --no-symkey-cache --pinentry-mode loopback --passphrase-fd 3 "$@" 3< <(printf '%s\n' "$backup_key")
}
printf 'Agora digite a senha NOVA do PostgreSQL no prompt local.\n'
pg_dump -W --format=custom --schema=public --lock-wait-timeout=15s | gpg_pipe --symmetric --cipher-algo AES256 --output "$partial"
# Drain the archive after TOC extraction so GPG authenticates the complete
# ciphertext; pipefail rejects an interrupted dump/decrypt.
gpg_pipe --decrypt "$partial" | { pg_restore --list; cat >/dev/null; } > "$tmp/toc.txt"
awk '$4=="TABLE" && $5=="DATA" && $6=="public" {print $7}' "$tmp/toc.txt" | LC_ALL=C sort > "$tmp/tables.txt"
n="$(wc -l < "$tmp/tables.txt" | tr -d '[:space:]')"
actual_hash="$(hash_file "$tmp/tables.txt")"
[[ "$n" == "$expected_count" && "$actual_hash" == "$expected_hash" ]] || {
  printf 'Cobertura divergente: %s entradas, esperado %s. Não ativar o piloto.\n' "$n" "$expected_count" >&2; exit 1;
}
gpg_pipe --decrypt "$partial" | pg_restore --file=/dev/null
mv "$partial" "$final"
chmod 600 "$final"
printf 'BACKUP APP PUBLIC VALIDADO: %s entradas TABLE DATA, arquivo: %s\n' "$n" "$final"
printf 'SHA-256: %s\n' "$(hash_file "$final")"
printf 'Cópia criptografada e leitura integral validadas; restauração em banco separado ainda não executada.\n'
printf 'Não compartilhe a frase-senha. O arquivo inclui dados sensíveis; não publique nem sincronize sem autorização.\n'
