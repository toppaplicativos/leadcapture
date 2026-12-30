#!/usr/bin/env bash
# Run on the owner's trusted Mac/Linux terminal, not on public CI.
# Read-only app schema backup. Never paste passwords into chat or a command.
set -euo pipefail
set +x
umask 077
for cmd in pg_dump pg_restore gpg curl; do
  command -v "$cmd" >/dev/null || { printf 'Instale %s antes de continuar.\n' "$cmd" >&2; exit 1; }
done
major="$(pg_dump --version | awk '{print $3}' | cut -d. -f1)"
[[ "$major" =~ ^[0-9]+$ ]] && (( major >= 17 )) || {
  printf 'Use PostgreSQL client 17 ou superior.\n' >&2; exit 1;
}
unset PGPASSWORD PGPASSFILE PGSERVICE PGSERVICEFILE
export PGHOST=aws-1-us-east-2.pooler.supabase.com
export PGPORT=5432
export PGDATABASE=postgres
export PGUSER=postgres.pkgqdewqaonkzhzprpgq
export PGSSLMODE=verify-full PGCONNECT_TIMEOUT=10
export PGOPTIONS='-c default_transaction_read_only=on'
export GPG_TTY="$(tty)"
dest="${1:-$HOME/Documents/LeadCapture-Backups}"
mkdir -p "$dest"; chmod 700 "$dest"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/leadcapture-backup.XXXXXXXX")"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
final="$dest/leadcapture-public-$stamp.dump.gpg"
partial="$final.partial"
trap 'rm -f "$partial"; rm -rf "$tmp"' EXIT
export PGSSLROOTCERT="$tmp/supabase-ca.crt"
curl -fsS --max-time 30 --proto '=https' 'https://supabase-downloads.s3-ap-southeast-1.amazonaws.com/prod/ssl/prod-ca-2021.crt' -o "$PGSSLROOTCERT"
printf 'Digite sua senha NOVA do PostgreSQL no prompt local. Ela não será registrada.\n'
pg_dump -W --format=custom --schema=public --lock-wait-timeout=15s --file="$tmp/public.dump"
pg_restore --list "$tmp/public.dump" > "$tmp/toc.txt"
n="$(grep -c 'TABLE DATA public ' "$tmp/toc.txt" || true)"
[[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) || { printf 'Arquivo sem entradas de dados.\n' >&2; exit 1; }
pg_restore --file=/dev/null "$tmp/public.dump"
printf 'Crie agora uma frase-senha própria para o arquivo criptografado e guarde no gerenciador de senhas.\n'
gpg --symmetric --cipher-algo AES256 --output "$partial" "$tmp/public.dump"
gpg --decrypt "$partial" | pg_restore --file=/dev/null
mv "$partial" "$final"
chmod 600 "$final"
printf 'BACKUP APP PUBLIC CONCLUÍDO: %s entradas TABLE DATA; arquivo: %s\n' "$n" "$final"
if command -v shasum >/dev/null; then shasum -a 256 "$final"; else sha256sum "$final"; fi
printf 'Não compartilhe a frase-senha. O arquivo inclui dados sensíveis do aplicativo e não deve ser publicado.\n'
