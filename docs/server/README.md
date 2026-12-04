# Hébergement sur le Raspberry Pi (« berry »)

Tout ce qu'il faut pour réinstaller l'hébergement de mes sites sur un Pi vierge. Ce dépôt est **public** : les adresses, comptes et mots de passe sont remplacés par des `<marqueurs>`. Les vraies valeurs sont dans l'archive de sauvegarde (voir [Sauvegarde](#sauvegarde)), jamais dans git.

| Fichier | Rôle |
|---|---|
| `backup.sh` | crée l'archive complète (bases, secrets, config, fichiers non versionnés) sur la machine locale |
| `config/apache/sites-available/*.conf` | vhosts des sites `tristan-bonnal.fr` (copies exactes) |
| `config/apache/mods-available/evasive.conf` | réglages anti-DoS de mod_evasive |
| `config/fail2ban/jail.d/customisation.local` | jails Apache ajoutées |
| `config/ddclient.conf.example` | DynHost OVH (IP publique dynamique) |
| `config/dhcpcd.conf.snippet` | IP fixe sur le réseau local |

Les fichiers de caissio.app (vhosts, scripts, services systemd, Matomo, formulaire de contact) sont versionnés dans le dépôt `caissio-site`, dossier `deploy/` : ne pas les dupliquer ici.

## Inventaire

**Matériel et système** : Raspberry Pi 4 Model B (4 Go), carte SD 29 Go (12 Go utilisés), Raspberry Pi OS 64 bits = Debian 11 *bullseye*, hostname `raspberry`, Wi-Fi (`wlan0`).

**Réseau** : IP locale fixe `<pi-lan-ip>` (dhcpcd), passerelle = la Bbox `<box-lan-ip>`. La box redirige 80, 443 et 22 vers le Pi. IP publique dynamique, mise à jour chez OVH par ddclient (DynHost). DNS chez OVH : un enregistrement DynHost par domaine racine, les sous-domaines en `CNAME` vers leur domaine racine (`blog.tristan-bonnal.fr` → `tristan-bonnal.fr`, `www`/`stats.caissio.app` → `caissio.app`).

**Accès** : utilisateur `<admin-user>` (UID 1000, sudo sans mot de passe via `/etc/sudoers.d/010_pi-nopasswd`), connexion par clé SSH. Alias côté WSL : `alias berry="ssh <admin-user>@<pi-lan-ip>"`.

**Services** (tous `enabled`) : apache2 (mpm_event), php8.1-fpm, php8.3-fpm, mariadb 10.5, redis-server (127.0.0.1:6379), fail2ban, ufw, ddclient, postfix (local uniquement), caissio-feedback (Node 24), timers `matomo-archive`, `matomo-backup`, `caissio-feedback-maintain`.

### Sites

| Domaine | Dossier | Dépôt GitHub (`TristanBonnal/…`) | Branche | Pile | PHP | Base |
|---|---|---|---|---|---|---|
| tristan-bonnal.fr | `/var/www/html/supreme-enigma` | `supreme-enigma` | master | Symfony 7.4 + Vite | **8.3** (FilesMatch du vhost) | `supreme-enigma` (compte dédié) + Redis |
| blog.tristan-bonnal.fr | `/var/www/html/blog-symfony` | `blog-symfony` | master | Symfony 5.4 | 8.1 | `blog` |
| ecommerce.tristan-bonnal.fr | `/var/www/html/ecommerce-symfony` | `ecommerce-symfony` | master | Symfony 5.4 | 8.1 | `ecommerce` |
| foodtruckapi.tristan-bonnal.fr | `/var/www/html/foodtruck-api` | `foodtruck-api` | master | Symfony 5.4 API + JWT | 8.1 | `foodtruck` |
| foodtruck.tristan-bonnal.fr | `/var/www/html/foodtruck-front` | `foodtruck-front` | master | PHP sans framework (`index.php`) | 8.1 | — |
| mypiggyback.tristan-bonnal.fr | `/var/www/html/my-piggy-bank-api` | `my-piggy-bank-api` | **main** | Symfony 5.4 API + JWT | 8.1 | `mypiggybank` |
| mypiggybank.tristan-bonnal.fr | `/var/www/html/my-piggy-bank-front` | `my-piggy-bank-front` | master | Vue (build statique `dist/`) | — | — |
| caissio.app (+ www) | `/srv/caissio/current` | `caissio-site` | — | Nuxt statique, déployé par la CI | — | — |
| stats.caissio.app | `/srv/matomo` | — (Matomo) | — | Matomo, pool FPM `matomo` | 8.3 | `matomo` (unix_socket) |

Les bases utilisent le compte MariaDB `admin` (privilèges globaux), sauf supreme-enigma (compte `supreme-enigma`, droits sur sa base) et Matomo (compte `matomo` authentifié par socket Unix).

## Sauvegarde

```bash
# Depuis WSL, à la racine du dépôt (cible SSH par défaut : l'hôte « berry » de ~/.ssh/config)
BACKUP_DIR=/mnt/c/Users/<windows-user>/backups/berry docs/server/backup.sh <admin-user>@<pi-lan-ip>
```

Produit `berry-AAAA-MM-JJ.tar` (~90 Mo) :

| Chemin dans l'archive | Contenu |
|---|---|
| `db/<base>.sql.gz` | dump de chaque base (avec `CREATE DATABASE`) |
| `db/all-grants.sql` | tous les comptes MariaDB avec leurs hash de mot de passe, prêts à rejouer |
| `sites.tgz` | `/var/www/html` sans `.git`, `vendor`, `node_modules`, `var` : donc les `.env.local`, les clés JWT (`config/jwt/*.pem`), les builds et fichiers non versionnés |
| `system.tgz` | `/etc` entier (dont `/etc/letsencrypt`, `ddclient.conf`, `caissio-feedback.env`, clés d'hôte SSH), `/usr/local/{bin,sbin}`, crontabs, `/var/lib/caissio-feedback` (messages du formulaire), `/srv/matomo/config` (contient le *salt* Matomo), `authorized_keys` |
| `git/<site>.txt`, `.diff`, `.stashN.diff` | remote, branche, commit, modifications locales et stashs de chaque site |
| `info/` | paquets installés (`apt-manual.txt`, `dpkg-selections.txt`), modules Apache, règles ufw, unités systemd, ACL, versions |

L'archive contient **tous les secrets** : la garder hors du Pi et hors de git. Sur `/mnt/c` les droits Unix ne s'appliquent pas : la chiffrer si elle part sur un cloud (`gpg -c berry-….tar`). La relancer après chaque changement de config ou au moins une fois par mois.

## Réinstallation pas à pas

Les commandes sont à lancer sur le Pi, en `<admin-user>` avec `sudo`. On suppose l'archive extraite dans `~/restore` :

```bash
mkdir ~/restore && tar xf berry-AAAA-MM-JJ.tar -C ~/restore
mkdir ~/restore/system ~/restore/sites
sudo tar xzf ~/restore/system.tgz -C ~/restore/system
tar xzf ~/restore/sites.tgz -C ~/restore/sites
```

### 1. Système

1. Flasher Raspberry Pi OS Lite 64 bits avec Raspberry Pi Imager : hostname `raspberry`, utilisateur `<admin-user>`, SSH activé avec la clé publique de WSL (`~/.ssh/id_ed25519.pub`), Wi-Fi.
   Debian 11 n'est plus maintenue (fin du support LTS en août 2026) : une version plus récente est préférable, en vérifiant que le dépôt sury fournit encore PHP 8.1 pour les sites Symfony 5.4.
2. Sudo sans mot de passe : `echo '<admin-user> ALL=(ALL) NOPASSWD: ALL' | sudo tee /etc/sudoers.d/010_pi-nopasswd`.
3. Garder la même identité SSH (évite l'alerte « host key changed ») : `sudo cp ~/restore/system/etc/ssh/ssh_host_* /etc/ssh/ && sudo systemctl restart ssh`.
4. IP fixe : ajouter `config/dhcpcd.conf.snippet` à `/etc/dhcpcd.conf` (sur Bookworm et plus : NetworkManager, `nmcli con mod … ipv4.method manual ipv4.addresses <pi-lan-ip>/24 ipv4.gateway <box-lan-ip>`), ou réserver l'IP dans la box. Vérifier la redirection 80/443/22 dans la box.

### 2. Paquets

```bash
# PHP de Sury (plusieurs versions côte à côte)
sudo apt install -y curl gnupg lsb-release ca-certificates apt-transport-https
curl -sSLo /tmp/debsuryorg.deb https://packages.sury.org/debsuryorg-archive-keyring.deb
sudo dpkg -i /tmp/debsuryorg.deb
echo "deb [signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" \
  | sudo tee /etc/apt/sources.list.d/php.list
# Node 24 (formulaire caissio)
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo bash -
sudo apt update

sudo apt install -y apache2 libapache2-mod-evasive mariadb-server redis-server \
  fail2ban ufw ddclient postfix git acl rsync python3-venv nodejs \
  php8.1-fpm php8.1-{bcmath,bz2,cli,curl,gd,igbinary,imagick,intl,mbstring,mysql,opcache,readline,redis,xml,zip} \
  php8.3-fpm php8.3-{bcmath,cli,curl,gd,igbinary,intl,mbstring,mysql,opcache,readline,redis,xml,zip}
sudo update-alternatives --set php /usr/bin/php8.1   # CLI par défaut = 8.1, supreme-enigma utilise php8.3 explicitement

# Composer (2.3.5 aujourd'hui, la dernière version convient)
curl -sS https://getcomposer.org/installer | sudo php8.3 -- --install-dir=/usr/local/bin --filename=composer

# Certbot dans un venv (version 3.1.0 aujourd'hui)
sudo python3 -m venv /opt/certbot
sudo /opt/certbot/bin/pip install --upgrade pip certbot certbot-apache
sudo ln -s /opt/certbot/bin/certbot /usr/bin/certbot
```

Postfix : choisir « Local only » (`inet_interfaces = loopback-only`), il ne sert qu'aux mails de fail2ban. `info/apt-manual.txt` liste tout ce qui était installé à la main, à comparer au besoin. Inutile de remettre le dépôt `packages.microsoft.com` (hirsute, obsolète).

### 3. Pare-feu

```bash
sudo ufw default deny incoming && sudo ufw default allow outgoing
sudo ufw limit 22/tcp
sudo ufw allow 80/tcp && sudo ufw allow 443/tcp
sudo ufw enable
```

L'ancienne config avait aussi `ufw limit 3306/tcp`, inutile puisque MariaDB n'écoute que sur 127.0.0.1 : ne pas le remettre. `ufw limit` refuse une 7ᵉ connexion SSH en 30 s : pour les scripts, réutiliser une connexion (`-o ControlMaster=auto -o ControlPath=~/.ssh/cm-%C -o ControlPersist=60`).

fail2ban :

```bash
sudo cp /etc/fail2ban/jail.conf /etc/fail2ban/jail.local
sudo sed -i 's/^destemail = .*/destemail = <alert-email>/; s/^sender = .*/sender = fail2ban@raspberry/' /etc/fail2ban/jail.local
sudo cp config/fail2ban/jail.d/customisation.local /etc/fail2ban/jail.d/
sudo systemctl restart fail2ban
```

Jails actives : `sshd` (défaut Debian), `apache-auth` et `apache-badbots` sur le log d'accès de supreme-enigma.

### 4. MariaDB et Redis

```bash
sudo mysql_secure_installation          # nouveau mot de passe root
sudo mysql < ~/restore/db/all-grants.sql # recrée tous les comptes avec leurs mots de passe d'origine
for f in ~/restore/db/*.sql.gz; do zcat "$f" | sudo mysql; done
```

`all-grants.sql` donne des droits sur des bases pas encore créées, ce que MariaDB accepte. Garder `bind-address = 127.0.0.1` (défaut). Comptes à ne pas recréer (supprimer leurs lignes d'`all-grants.sql`) : `nom_utilisateur_choisi` et `tristan-bonnal`, vestiges avec privilèges globaux, `supreme-enigma@%`, et `phpmyadmin` si phpMyAdmin n'est pas réinstallé.

Redis : config par défaut (127.0.0.1:6379, sans mot de passe), utilisé par supreme-enigma (`REDIS_URL=redis://localhost`).

### 5. Apache et PHP-FPM

```bash
sudo a2dismod mpm_prefork php8.1 2>/dev/null; sudo a2enmod mpm_event
sudo a2enmod proxy proxy_fcgi proxy_http setenvif ssl headers deflate alias dir rewrite http2 evasive
sudo a2enconf php8.1-fpm        # handler PHP global = 8.1 ; supreme-enigma et Matomo le surchargent dans leur vhost
sudo cp config/apache/mods-available/evasive.conf /etc/apache2/mods-available/evasive.conf
sudo sed -i 's/<box-lan-ip>/IP-DE-LA-BOX/' /etc/apache2/mods-available/evasive.conf   # IP locale réelle de la box
sudo mkdir -p /var/log/apache2/mod_evasive && sudo chown www-data /var/log/apache2/mod_evasive
sudo a2dissite 000-default
```

mod_evasive doit laisser passer la rafale d'une visite (~30 requêtes) : garder `DOSPageCount 10`, `DOSSiteCount 150`, `DOSBlockingPeriod 60`. Pools FPM : `www` par défaut pour 8.1 et 8.3 (socket `/run/php/php8.X-fpm.sock`, `pm.max_children = 5`), pool `matomo` installé par le setup de caissio.

Les vhosts ne s'activent qu'une fois les certificats présents (étape 7).

### 6. Sites `tristan-bonnal.fr`

Le Pi n'a pas de clé SSH GitHub : cloner en HTTPS (tous les dépôts sont publics).

```bash
sudo chown <admin-user>:www-data /var/www /var/www/html && sudo chmod 770 /var/www /var/www/html
sudo setfacl -m u:www-data:rwx /var/www /var/www/html
cd /var/www/html
for r in supreme-enigma blog-symfony ecommerce-symfony foodtruck-api foodtruck-front my-piggy-bank-api my-piggy-bank-front; do
  git clone https://github.com/TristanBonnal/$r.git
done
git -C my-piggy-bank-api checkout main

# Copie de travail de la prod par-dessus les clones : .env.local, clés JWT, sons et traductions
# de supreme-enigma, build Vue, modifications locales non commitées (détail dans ~/restore/git/)
rsync -a ~/restore/sites/ /var/www/html/

for d in blog-symfony ecommerce-symfony foodtruck-api my-piggy-bank-api; do
  (cd $d && APP_ENV=prod composer install --no-dev -o && php bin/console cache:clear --env=prod)
done
cd supreme-enigma && php8.3 /usr/local/bin/composer install --no-dev -o && php8.3 bin/console cache:clear --env=prod && cd ..

sudo chgrp -R www-data /var/www/html/* && chmod -R g+rwX,o-rwx /var/www/html/*
mkdir -p */var/log    # les vhosts écrivent leurs logs dans <site>/var/log
# supreme-enigma écrit son cache de routes à l'exécution : ACL par défaut sur var/
sudo setfacl -R -m u:www-data:rwX,u:<admin-user>:rwX -m d:u:www-data:rwX,d:u:<admin-user>:rwX supreme-enigma/var
```

Spécificités :
- **supreme-enigma** : les assets (`public/build/`) ne sont pas versionnés et le Pi n'a pas de Node à jour pour Vite : ils sont dans `sites.tgz`, sinon les construire dans WSL (`pnpm dlx npm@10 ci && node node_modules/vite/bin/vite.js build`) et les envoyer avec `rsync -rlt --delete --chmod=D755,F644 public/build/ <admin-user>@<pi-lan-ip>:/var/www/html/supreme-enigma/public/build/`. Les sons de `assets/sounds/` et `translations/` ne sont pas versionnés : ils viennent de `sites.tgz`. Variables de `.env.local` : `APP_ENV`, `DATABASE_URL`, `MAILJET_API_KEY`, `MAILJET_API_SECRET`, `ALARM_PASSWORD`.
- **foodtruck-api / my-piggy-bank-api** : `.env.local` (`DATABASE_URL`, `JWT_PASSPHRASE`…) et `config/jwt/{private,public}.pem` viennent de `sites.tgz`. Sans eux, régénérer avec `php bin/console lexik:jwt:generate-keypair` (les jetons existants deviennent invalides).
- **my-piggy-bank-front** : servi depuis `dist/` (dans `sites.tgz`) ; sinon `npm ci && npm run build` sur une machine avec Node.
- **Mot de passe des `DATABASE_URL`** : il contient un `+`, que Doctrine lit tel quel (`rawurldecode`). Un outil qui décode l'URL avec `urldecode` le transforme en espace et l'accès est refusé.

Déploiement courant de supreme-enigma : `git fetch https://github.com/TristanBonnal/supreme-enigma.git master:refs/remotes/origin/master && git merge --ff-only origin/master`, puis composer et `cache:clear` comme ci-dessus. Si `cache:clear` échoue sur le log du jour créé par www-data : `sudo setfacl -m u:<admin-user>:rw var/log/prod-$(date +%F).log`.

### 7. Certificats Let's Encrypt

Option rapide : restaurer les certificats existants (valables jusqu'au 22/01/2027 pour tristan-bonnal.fr, mars 2027 pour caissio).

```bash
sudo cp -a ~/restore/system/etc/letsencrypt /etc/
```

Sinon (DNS déjà pointé sur la nouvelle IP, ports 80/443 ouverts), un certificat par vhost :

```bash
sudo a2ensite 000-default   # temporairement, pour le challenge HTTP
for d in tristan-bonnal.fr blog.tristan-bonnal.fr ecommerce.tristan-bonnal.fr foodtruckapi.tristan-bonnal.fr \
         foodtruck.tristan-bonnal.fr mypiggyback.tristan-bonnal.fr mypiggybank.tristan-bonnal.fr; do
  sudo certbot certonly --apache --key-type ecdsa -d $d
done
sudo a2dissite 000-default
```

Puis activer les vhosts :

```bash
sudo cp config/apache/sites-available/*.conf /etc/apache2/sites-available/
sudo a2ensite supreme-enigma blog ecommerce foodtruck-api foodtruck-front mypiggyback mypiggybank-front
sudo apache2ctl configtest && sudo systemctl reload apache2
```

**Renouvellement automatique** : avec certbot installé par pip, il n'y a ni `certbot.timer` ni cron effectif (`/etc/cron.d/certbot` ne tourne pas quand systemd est présent). Le créer :

```bash
sudo tee /etc/systemd/system/certbot-renew.service >/dev/null <<'EOF'
[Unit]
Description=Renew Let's Encrypt certificates
[Service]
Type=oneshot
ExecStart=/usr/bin/certbot renew -q --deploy-hook "systemctl reload apache2"
EOF
sudo tee /etc/systemd/system/certbot-renew.timer >/dev/null <<'EOF'
[Unit]
Description=Twice-daily Let's Encrypt renewal check
[Timer]
OnCalendar=*-*-* 00,12:00
RandomizedDelaySec=1h
Persistent=true
[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload && sudo systemctl enable --now certbot-renew.timer
sudo certbot renew --dry-run
```

### 8. DynHost (IP publique)

```bash
sudo cp config/ddclient.conf.example /etc/ddclient.conf   # puis remplir logins/mots de passe (archive : system/etc/ddclient.conf)
sudo chmod 600 /etc/ddclient.conf
sudo systemctl restart ddclient
dig +short tristan-bonnal.fr   # depuis l'extérieur : doit donner l'IP publique de la box
```

`use=web` est cassé (il lit `1.0.1.1` dans le cookie `__cf_bm` de Cloudflare) : garder `use=cmd` avec curl. Ancien script `/usr/local/sbin/dyndns.sh` (désactivé dans la crontab, et bogué : il lit `$DYNHOST_PASSWORD` au lieu de `$DYNHOST_PASS`) : inutile.

### 9. caissio.app, stats.caissio.app et formulaire de contact

Tout est dans le dépôt `caissio-site`, dossier `deploy/` (lire son `README.md`) :

1. Clé de déploiement de la CI : la clé publique est dans l'archive (`system/home/deploy/.ssh/authorized_keys`) ; `deploy/setup.sh <clé>.pub` crée l'utilisateur `deploy`, `/srv/caissio`, les scripts `/usr/local/bin/caissio-*`, les sudoers et le vhost.
2. Certificat : `certbot certonly --apache -d caissio.app -d www.caissio.app` (ou restauré à l'étape 7), puis relancer `setup.sh`.
3. Matomo : `deploy/matomo/setup.sh` (utilisateur et pool FPM `matomo`, base `matomo`, vhost `stats.caissio.app`, timers d'archivage et de sauvegarde). Restaurer ensuite `system/srv/matomo/config/config.ini.php` (le *salt* est nécessaire) ; la base est restaurée à l'étape 4.
4. Formulaire : `deploy/feedback/setup.sh` (utilisateur `caissio-feedback`, service et timer). Restaurer `/etc/caissio-feedback.env` (`FEEDBACK_SECRET`, `SMTP_USER`, `SMTP_PASSWORD`) et les messages : `sudo cp -a ~/restore/system/var/lib/caissio-feedback /var/lib/`.
5. Relancer le workflow de déploiement de `caissio-site` pour publier une release dans `/srv/caissio/current`. Si l'IP ou le port SSH change, mettre à jour les secrets GitHub du dépôt.

## Vérifications

```bash
for u in tristan-bonnal.fr blog.tristan-bonnal.fr ecommerce.tristan-bonnal.fr foodtruck.tristan-bonnal.fr \
         foodtruckapi.tristan-bonnal.fr mypiggyback.tristan-bonnal.fr mypiggybank.tristan-bonnal.fr \
         caissio.app stats.caissio.app; do
  printf '%-32s %s\n' $u "$(curl -s -o /dev/null -w '%{http_code}' https://$u/)"
done
systemctl --failed
systemctl list-timers --no-pager
sudo fail2ban-client status
```

Codes attendus : 200, sauf 404 à la racine des deux API (foodtruckapi, mypiggyback). Pour voir une erreur PHP de supreme-enigma (Monolog écrit sur stderr, invisible via FPM) : `sudo -u www-data env REQUEST_URI=/ REQUEST_METHOD=GET SCRIPT_NAME=/index.php php8.3 public/index.php`.

## Points à revoir à la prochaine installation

- Le renouvellement automatique des certificats a manqué jusqu'au 05/12/2026 (timer de l'étape 7 ajouté ce jour-là) : ne pas l'oublier.
- `/var/www/html/my-piggy-bank-api/var` pèse 2 Go (logs) : à purger ou faire tourner.
- `ServerSignature On` et `ServerTokens OS` dans `security.conf` : passer à `Off` / `Prod`.
- phpMyAdmin installé et exposé sur `/phpmyadmin` pour tous les vhosts (la règle `Require local` vise un mauvais chemin) : ne pas le réinstaller, ou le restreindre au réseau local.
- Comptes système et MariaDB inutilisés (`temp`, `nom_utilisateur_choisi`, `tristan-bonnal`, `supreme-enigma@%`), dépôt apt Microsoft obsolète.
- Les sites Symfony 5.4 tournent sur PHP 8.1, qui n'a plus de correctifs de sécurité depuis fin 2025.
