#!/usr/bin/env bash
# Pull a full backup of the Raspberry Pi hosting (configs, secrets, databases,
# untracked site files) into a local, owner-only tar archive.
#
# Usage: docs/server/backup.sh [ssh-target]      (default target: berry)
#        BACKUP_DIR=/some/dir docs/server/backup.sh user@host
#
# The archive holds secrets (.env.local, JWT keys, TLS keys, DynHost and SMTP
# credentials, database dumps): never commit it, keep it off the Pi.
set -euo pipefail

target="${1:-berry}"
backup_dir="${BACKUP_DIR:-$HOME/backups/berry}"
out="$backup_dir/berry-$(date +%F).tar"

umask 077
mkdir -p "$backup_dir"

ssh -o BatchMode=yes -o ControlMaster=auto -o ControlPath="$HOME/.ssh/cm-%C" \
  -o ControlPersist=60 "$target" 'bash -s' > "$out.tmp" <<'REMOTE'
set -euo pipefail
work=$(sudo mktemp -d)
trap 'sudo rm -rf "$work"' EXIT
sudo chown "$USER" "$work"
mkdir "$work/db" "$work/info" "$work/git"
log() { echo "[backup] $*" >&2; }

# Databases: each Symfony app dumps its own database with its own credentials.
for env in /var/www/html/*/.env.local; do
  app=$(basename "$(dirname "$env")")
  url=$(grep -E '^DATABASE_URL=' "$env" | tail -1 | cut -d= -f2- | tr -d "\"'" || true)
  [ -n "$url" ] || continue
  IFS=$'\t' read -r user pass host port db < <(php -r '$u = parse_url($argv[1]);
    echo implode("\t", [rawurldecode($u["user"]), rawurldecode($u["pass"] ?? ""), $u["host"],
      $u["port"] ?? 3306, ltrim($u["path"], "/")]), "\n";' "$url")
  log "dump $db ($app)"
  MYSQL_PWD="$pass" mysqldump -u "$user" -h "$host" -P "$port" --single-transaction \
    --routines --databases "$db" | gzip > "$work/db/$db.sql.gz"
  MYSQL_PWD="$pass" mysql -u "$user" -h "$host" -P "$port" -N -e 'SHOW GRANTS' \
    > "$work/db/grants-$app.sql"
  # Accounts with global privileges can also export every MariaDB account.
  if [ ! -s "$work/db/all-grants.sql" ] && MYSQL_PWD="$pass" mysql -u "$user" -h "$host" \
      -P "$port" -N -e 'SELECT 1 FROM mysql.user LIMIT 1' > /dev/null 2>&1; then
    MYSQL_PWD="$pass" mysql -u "$user" -h "$host" -P "$port" -N \
      -e "SELECT CONCAT('\`', user, '\`@\`', host, '\`') FROM mysql.user
          WHERE user NOT IN ('mariadb.sys', 'mysql', 'root')" |
      while read -r account; do
        MYSQL_PWD="$pass" mysql -u "$user" -h "$host" -P "$port" -N \
          -e "SHOW GRANTS FOR $account" | sed 's/$/;/'
      done > "$work/db/all-grants.sql"
  fi
done
log "dump matomo"
sudo -u matomo mysqldump --single-transaction --routines --databases matomo \
  | gzip > "$work/db/matomo.sql.gz"
sudo -u matomo mysql -N -e 'SHOW GRANTS' > "$work/db/grants-matomo.sql"

# Git state of each site: what to clone back, and local changes git alone loses.
for dir in /var/www/html/*/; do
  app=$(basename "$dir")
  {
    git -C "$dir" remote -v
    git -C "$dir" branch --show-current
    git -C "$dir" log -1 --format='%H %ci %s'
    echo '--- status'
    git -C "$dir" -c core.fileMode=false status --short
    echo '--- stashes'
    git -C "$dir" stash list
  } > "$work/git/$app.txt" 2>&1 || true
  git -C "$dir" -c core.fileMode=false diff > "$work/git/$app.diff" 2>/dev/null || true
  for i in $(seq 0 $(( $(git -C "$dir" stash list 2>/dev/null | wc -l) - 1 ))); do
    git -C "$dir" stash show -p --include-untracked "stash@{$i}" \
      > "$work/git/$app.stash$i.diff" 2>/dev/null || true
  done
done

# Files: sites without what composer, npm or git restore; system config; app state.
log "archive files"
sudo tar -C /var/www/html -czf "$work/sites.tgz" \
  --exclude='./*/.git' --exclude='./*/vendor' --exclude='./*/node_modules' \
  --exclude='./*/var' --exclude='./*/public/bundles' .
sudo tar -czf "$work/system.tgz" --ignore-failed-read /etc /usr/local/bin /usr/local/sbin \
  /var/spool/cron/crontabs /var/lib/caissio-feedback /srv/matomo/config \
  /home/*/.ssh/authorized_keys /home/*/reboots.txt 2>/dev/null || true

# Inventory, to reinstall the same packages and modules.
log "inventory"
{
  cat /etc/os-release; uname -a
  php8.1 -v | head -1; php8.3 -v | head -1; node -v; composer --version 2>/dev/null
  certbot --version; mysql --version
} > "$work/info/versions.txt" 2>&1
apt-mark showmanual > "$work/info/apt-manual.txt"
dpkg --get-selections > "$work/info/dpkg-selections.txt"
/opt/certbot/bin/pip freeze > "$work/info/certbot-pip.txt" 2>/dev/null || true
apache2ctl -M > "$work/info/apache-modules.txt" 2>&1 || true
ls -l /etc/apache2/sites-enabled /etc/apache2/conf-enabled > "$work/info/apache-enabled.txt"
sudo ufw status verbose > "$work/info/ufw.txt"
systemctl list-unit-files --state=enabled --no-pager > "$work/info/systemd-enabled.txt"
systemctl list-timers --all --no-pager > "$work/info/systemd-timers.txt"
sudo getfacl -R /var/www/html/supreme-enigma/var /var/www/html /srv 2>/dev/null \
  | grep -v '^$' > "$work/info/acl.txt" || true
crontab -l > "$work/info/crontab-$USER.txt" 2>/dev/null || true

sudo tar -C "$work" -cf - .
REMOTE

mv "$out.tmp" "$out"
echo "Backup written: $out ($(du -h "$out" | cut -f1))"
tar -tf "$out" | sed 's/^/  /'
