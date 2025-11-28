#!/bin/bash

# =========================
# Script de gestion des quotas optimisé
# =========================

# Configuration générale
ADMIN="root"
EMAIL_ALERT="jodamaminiaina492@gmail.com"
SCRIPT_PATH="$(realpath "$0")"
LOG_DIR="/var/log/quota"

# Partitions et options (format: MNT:DEV:FLAGS:TYPE)
PARTITIONS=(
    "/mnt/test:/dev/loop6p1:usrquota,grpquota:disque"
    "/mnt/data:/dev/loop6p2:usrquota,grpquota:inodes"
)

# Limites utilisateurs (Mo) et inodes
USER_QUOTAS=(500 700)        # soft / hard pour disque
USER_INODES=(1000 1500)      # soft / hard pour inodes
GROUP_QUOTAS=(5120 7168)     # soft / hard pour disque
GROUP_INODES=(2000 2500)     # soft / hard pour inodes

# Vérifier si exécuté en root
if [ "$(id -u)" -ne 0 ]; then
    echo "ERREUR : Ce script doit être exécuté en root !" >&2
    exit 1
fi

# -------------------------
# Fonctions utilitaires
# -------------------------

installer_dependances() {
    echo "[INFO] Installation des paquets nécessaires..."
    apt-get update -y
    apt-get install -y quota mailutils
}

creer_points_de_montage() {
    for entry in "${PARTITIONS[@]}"; do
        IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"
        mkdir -p "$MNT"
    done
}

mettre_a_jour_fstab() {
    for entry in "${PARTITIONS[@]}"; do
        IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"
        if ! grep -qs "$DEV" /etc/fstab; then
            echo "$DEV $MNT ext4 defaults,$FLAGS 0 0" >> /etc/fstab
        fi
    done
    systemctl daemon-reload
}

monter_partitions() {
    for entry in "${PARTITIONS[@]}"; do
        IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"
        if mountpoint -q "$MNT"; then
            mount -o remount,$FLAGS "$MNT"
        else
            mount -o $FLAGS "$MNT"
        fi
    done
}

initialiser_quotas() {
    for entry in "${PARTITIONS[@]}"; do
        IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"
        quotaoff "$MNT" 2>/dev/null
        quotacheck -cugf "$MNT" >/dev/null
        quotaon "$MNT"
    done
}

definir_quotas_utilisateurs() {
    mkdir -p /etc/quota
    cat > /etc/quota/test_users.conf <<EOF
bob:10240:12288
jean:10240:12288
EOF
}

appliquer_quotas() {
    USERS=$(awk -F: '$3>=1000 {print $1}' /etc/passwd)
    GROUPS=$(awk -F: '$3>=1000 {print $1}' /etc/group)

    for entry in "${PARTITIONS[@]}"; do
        IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"

        for user in $USERS; do
            case $TYPE in
                disque)
                    setquota -u "$user" $((USER_QUOTAS[0]*1024)) $((USER_QUOTAS[1]*1024)) 0 0 "$MNT"
                    ;;
                inodes)
                    setquota -u "$user" 0 0 $((USER_INODES[0])) $((USER_INODES[1])) "$MNT"
                    ;;
            esac
        done

        for group in $GROUPS; do
            case $TYPE in
                disque)
                    setquota -g "$group" $((GROUP_QUOTAS[0]*1024)) $((GROUP_QUOTAS[1]*1024)) 0 0 "$MNT"
                    ;;
                inodes)
                    setquota -g "$group" 0 0 $((GROUP_INODES[0])) $((GROUP_INODES[1])) "$MNT"
                    ;;
            esac
        done
    done
}

verification_quotas() {
    USERS=$(awk -F: '$3>=1000 {print $1}' /etc/passwd)
    for user in $USERS; do
        for entry in "${PARTITIONS[@]}"; do
            IFS=':' read -r MNT DEV FLAGS TYPE <<< "$entry"

            if [[ $TYPE == "disque" ]]; then
                used=$(quota -u "$user" "$MNT" | awk 'NR==3 {print $2}')
                soft=$(quota -u "$user" "$MNT" | awk 'NR==3 {print $3}')
            else
                used=$(quota -u "$user" "$MNT" | awk 'NR==4 {print $2}')
                soft=$(quota -u "$user" "$MNT" | awk 'NR==4 {print $3}')
            fi

            if [[ -n "$used" && -n "$soft" && "$used" -ge "$soft" ]]; then
                echo "[ALERTE] $user a dépassé le quota sur $MNT ($used/$soft)" | \
                    mail -s "ALERTE QUOTA: $MNT" "$user,$ADMIN"
            fi
        done
    done
}

generer_rapport() {
    mkdir -p "$LOG_DIR"
    local RAPPORT="$LOG_DIR/quota_rapport_$(date +%Y-%m-%d).txt"
    repquota -a > "$RAPPORT" 2>/dev/null
    echo "$RAPPORT"
}

envoyer_rapport() {
    local fichier="$1"
    mail -s "Rapport quotas — $(hostname)" "$EMAIL_ALERT" < "$fichier"
}

planifier_cron() {
    CRON_JOB="0 7 * * 1 $SCRIPT_PATH"
    if ! crontab -l 2>/dev/null | grep -F "$SCRIPT_PATH" >/dev/null; then
        (crontab -l 2>/dev/null; echo "$CRON_JOB") | crontab -
        echo "[INFO] Cron hebdomadaire ajouté."
    fi
}

# =========================
# Exécution principale
# =========================

main() {
    echo "=== Démarrage du script quotas ==="
    installer_dependances
    creer_points_de_montage
    mettre_a_jour_fstab
    monter_partitions
    initialiser_quotas
    definir_quotas_utilisateurs
    appliquer_quotas
    verification_quotas
    rapport=$(generer_rapport)
    envoyer_rapport "$rapport"
    planifier_cron
    echo "=== Gestion des quotas terminée ==="
}

main
