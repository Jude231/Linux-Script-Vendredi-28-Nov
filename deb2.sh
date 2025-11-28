#!/bin/bash
set -euo pipefail

# ===============================
# CONFIGURATION
# ===============================
DEPOT="/var/www/depot"
DEBS="$DEPOT/debs"
APACHE_CONF="/etc/apache2/sites-available/depot.conf"
SERVER="depot.local"
INDEX_HTML="$DEPOT/index2.html"
MIRROR_LIST="/etc/apt/sources.list.d/mirror.list"

# ===============================
# FONCTIONS
# ===============================

die() { echo "[ERREUR] $1" >&2; exit 1; }
root_check() { [[ $EUID -eq 0 ]] || die "Exécuter avec sudo/root"; }

install_deps() {
    apt update -qq || true
    apt install -y apache2 dpkg-dev >/dev/null 2>&1 || die "Impossible d'installer Apache/dpkg-dev"
}

prepare() { mkdir -p "$DEBS"; }

copy_debs() { cp -n /var/cache/apt/archives/*.deb "$DEBS/" 2>/dev/null || true; }

make_packages() {
    (cd "$DEBS" && dpkg-scanpackages --multiversion . /dev/null > Packages 2>/dev/null && gzip -c Packages > Packages.gz 2>/dev/null)
}
generate_index() {
    {
        cat <<HTML
<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<title>Dépôt local APT - $SERVER</title>
</head>
<body>
<h1>Dépôt local APT - $SERVER</h1>
<table border="1">
<tr><th>Paquet</th><th>Lien</th></tr>
HTML

        for f in "$DEBS"/*.deb; do
            [[ -f "$f" ]] || continue
            b=$(basename "$f")
            echo "<tr><td>$b</td><td><a href=\"debs/$b\">Télécharger</a></td></tr>"
        done

        echo "</table></body></html>"
    } > "$INDEX_HTML"
}

setup_apache() {
    [[ -f "$APACHE_CONF" ]] || cat > "$APACHE_CONF" <<APC
<VirtualHost *:80>
    ServerName $SERVER
    DocumentRoot $DEPOT
    DirectoryIndex index2.html
    <Directory $DEPOT>
        Require all granted
    </Directory>
    Alias /debs $DEBS
    <Directory $DEBS>
        Require all granted
    </Directory>
</VirtualHost>
APC

    a2dissite 000-default >/dev/null 2>&1 || true
    a2ensite depot.conf >/dev/null 2>&1 || die "Impossible d'activer depot.conf"
    systemctl reload apache2 >/dev/null 2>&1 || systemctl restart apache2 >/dev/null 2>&1
}

update_hosts() {
    ip=$(hostname -I | awk '{print $1}')
    grep -q "$SERVER" /etc/hosts 2>/dev/null || echo "$ip $SERVER" >> /etc/hosts
}

write_mirror() { echo "deb [trusted=yes] http://$SERVER/debs ./" > "$MIRROR_LIST"; }

# ===============================
# MAIN
# ===============================
main() {
    root_check
    install_deps
    prepare
    copy_debs
    make_packages
    generate_index
    setup_apache
    update_hosts
    write_mirror
    echo "Accéder au dépôt : http://$SERVER"
}

main
