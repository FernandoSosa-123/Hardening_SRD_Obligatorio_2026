#!/usr/bin/env bash
# =============================================================================
#  hardening-debian.sh
#  Endurecimiento (hardening) de un servidor Debian 13 "trixie" recién instalado,
#  basado en el CIS Benchmark para Debian Linux 13.
#
#  Es la versión autónoma de la plantilla de hardening usada en srv-deb01 del
#  laboratorio "Obligatorio – Seguridad en Redes y Datos 2026". Aplica los mismos
#  controles, pero sin Ansible y sin ninguna dependencia del laboratorio
#  (no enrola en FreeIPA, no instala el agente de Wazuh, no usa IPs propias).
#
#  Uso (como un usuario con sudo, NO como root directamente):
#      sudo ./hardening-debian.sh [opciones]
#
#  Opciones:
#      --ssh-desde CIDR[,CIDR...]   Orígenes desde los que se permite SSH
#                                   (ej. 10.0.2.2 con NAT de VirtualBox,
#                                    192.168.1.0/24 con adaptador puente).
#                                   Si se omite, se permite desde cualquier IPv4.
#      --usuario NOMBRE             Usuario que mantiene el acceso por SSH
#                                   (por defecto, el que ejecutó sudo).
#      --permitir-contrasena-ssh    Mantiene el login SSH con contraseña.
#                                   Se activa solo si el usuario no tiene clave.
#      --sin-auditoria-inmutable    No bloquea las reglas de auditd (-e 2).
#      --extras-lynis               Agrega controles extra que mejoran el
#                                   puntaje de Lynis (ver README).
#      --reiniciar                  Reinicia el equipo al terminar.
#      --si                         No pide confirmación.
#      -h, --ayuda                  Muestra esta ayuda.
#
#  Registro de la ejecución: /var/log/hardening-debian.log
#  Respaldo de los archivos modificados: /root/hardening-respaldo-<fecha>/
# =============================================================================

set -Eeuo pipefail

# -----------------------------------------------------------------------------
# 0. Variables y valores por defecto
# -----------------------------------------------------------------------------
SSH_DESDE=""                    # vacío = cualquier IPv4
USUARIO="${SUDO_USER:-}"        # usuario que conserva el acceso
PERMITIR_CONTRASENA_SSH="no"
AUDITORIA_INMUTABLE="si"
EXTRAS_LYNIS="no"
REINICIAR="no"
CONFIRMAR="si"

FECHA="$(date +%Y%m%d-%H%M%S)"
REGISTRO="/var/log/hardening-debian.log"
RESPALDO="/root/hardening-respaldo-${FECHA}"
export DEBIAN_FRONTEND=noninteractive

# Paquetes que forman la línea base (CIS 1.x, 2.x, 5.x, 6.x)
PAQUETES_BASE=(sudo chrony apparmor apparmor-utils libpam-pwquality
               unattended-upgrades rsync lynis nftables auditd audispd-plugins)

# Servicios y clientes innecesarios o inseguros (CIS 2.x). Se eliminan si están.
PAQUETES_PROHIBIDOS=(telnet inetutils-telnet rsh-client talk nis ftp tnftp
                     avahi-daemon cups rpcbind xinetd snmpd nfs-kernel-server
                     isc-dhcp-server slapd bind9 vsftpd apache2 squid samba
                     ufw firewalld)

# Módulos del kernel deshabilitados (CIS 1.1.1.x sistemas de archivos, 3.2.x red)
MODULOS_DESHABILITADOS=(cramfs freevxfs hfs hfsplus jffs2 usb-storage
                        dccp sctp rds tipc)

BANNER_TEXTO="Acceso restringido a personal autorizado.
Toda la actividad es registrada y monitoreada."

# -----------------------------------------------------------------------------
# 1. Funciones auxiliares
# -----------------------------------------------------------------------------
info()  { printf '\033[1;34m[INFO]\033[0m  %s\n' "$*"; }
ok()    { printf '\033[1;32m[ OK ]\033[0m  %s\n' "$*"; }
aviso() { printf '\033[1;33m[AVISO]\033[0m %s\n' "$*"; }
error() { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
seccion() { printf '\n\033[1m==== %s ====\033[0m\n' "$*"; }

ayuda() { sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# Guarda una copia de un archivo antes de modificarlo (una sola vez por ejecución).
respaldar() {
  local f="$1"
  [[ -e "$f" ]] || return 0
  mkdir -p "${RESPALDO}$(dirname "$f")"
  [[ -e "${RESPALDO}${f}" ]] || cp -a "$f" "${RESPALDO}${f}"
}

# Escribe el contenido recibido por la entrada estándar en un archivo, con permisos.
#   uso: escribir RUTA MODO <<'EOF' ... EOF
escribir() {
  local ruta="$1" modo="$2"
  respaldar "$ruta"
  mkdir -p "$(dirname "$ruta")"
  cat > "$ruta"
  chmod "$modo" "$ruta"
  chown root:root "$ruta"
}

# Fija "CLAVE valor" en un archivo de estilo login.defs (reemplaza o agrega la línea).
fijar_clave() {
  local archivo="$1" clave="$2" valor="$3" sep="${4:- }"
  respaldar "$archivo"
  if grep -Eq "^[#[:space:]]*${clave}[[:space:]=]" "$archivo"; then
    sed -i -E "s|^[#[:space:]]*${clave}[[:space:]=].*|${clave}${sep}${valor}|" "$archivo"
  else
    printf '%s%s%s\n' "$clave" "$sep" "$valor" >> "$archivo"
  fi
}

trap 'error "Falló la línea $LINENO. Revisá ${REGISTRO}. Respaldo en ${RESPALDO}"' ERR

# -----------------------------------------------------------------------------
# 2. Argumentos
# -----------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ssh-desde)               SSH_DESDE="${2:?Falta el valor de --ssh-desde}"; shift 2 ;;
    --usuario)                 USUARIO="${2:?Falta el valor de --usuario}"; shift 2 ;;
    --permitir-contrasena-ssh) PERMITIR_CONTRASENA_SSH="si"; shift ;;
    --sin-auditoria-inmutable) AUDITORIA_INMUTABLE="no"; shift ;;
    --extras-lynis)            EXTRAS_LYNIS="si"; shift ;;
    --reiniciar)               REINICIAR="si"; shift ;;
    --si)                      CONFIRMAR="no"; shift ;;
    -h|--ayuda)                ayuda ;;
    *) error "Opción desconocida: $1 (usá --ayuda)" ;;
  esac
done

# -----------------------------------------------------------------------------
# 3. Comprobaciones previas (evitan dejar el equipo sin acceso)
# -----------------------------------------------------------------------------
[[ $EUID -eq 0 ]] || error "Ejecutalo con sudo: sudo $0"

# Todo lo que se muestra en pantalla también queda en el registro.
exec > >(tee -a "$REGISTRO") 2>&1
seccion "Hardening de Debian – ${FECHA}"

. /etc/os-release
if [[ "${ID:-}" != "debian" || "${VERSION_ID:-}" != "13" ]]; then
  aviso "Pensado para Debian 13; este equipo es ${PRETTY_NAME:-desconocido}."
  [[ "$CONFIRMAR" == "no" ]] || { read -rp "¿Continuar igual? [s/N] " r; [[ "$r" =~ ^[sS]$ ]] || exit 1; }
fi

[[ -n "$USUARIO" ]] || error "No sé qué usuario conserva el acceso. Ejecutá con sudo desde ese usuario o usá --usuario."
id "$USUARIO" >/dev/null 2>&1 || error "El usuario '$USUARIO' no existe."
[[ "$USUARIO" != "root" ]] || error "El usuario de acceso no puede ser root (root queda bloqueado)."

# El usuario tiene que poder usar sudo: después de este script, root no inicia sesión.
id -nG "$USUARIO" | tr ' ' '\n' | grep -qx sudo \
  || error "'$USUARIO' no está en el grupo sudo. Agregalo antes (usermod -aG sudo $USUARIO) o te quedás sin administración."

# Si el usuario no tiene clave SSH, se mantiene el login por contraseña para no perder el acceso.
CASA_USUARIO="$(getent passwd "$USUARIO" | cut -d: -f6)"
if [[ ! -s "${CASA_USUARIO}/.ssh/authorized_keys" && "$PERMITIR_CONTRASENA_SSH" == "no" ]]; then
  aviso "'$USUARIO' no tiene claves en ${CASA_USUARIO}/.ssh/authorized_keys."
  aviso "Se mantiene el login SSH con contraseña para no perder el acceso (ver README para usar solo clave)."
  PERMITIR_CONTRASENA_SSH="si"
fi

# Orígenes SSH para el firewall. Sin valor: cualquier IPv4 (con aviso).
if [[ -z "$SSH_DESDE" ]]; then
  ORIGENES_SSH="0.0.0.0/0"
  aviso "No se indicó --ssh-desde: el firewall permite SSH desde cualquier IPv4."
else
  ORIGENES_SSH="$(echo "$SSH_DESDE" | tr -d ' ' | sed 's/,/, /g')"
fi

cat <<RESUMEN

  Usuario con acceso SSH ........ ${USUARIO}
  SSH permitido desde ........... ${ORIGENES_SSH}
  SSH con contraseña ............ ${PERMITIR_CONTRASENA_SSH}
  auditd inmutable (-e 2) ....... ${AUDITORIA_INMUTABLE}
  Extras para Lynis ............. ${EXTRAS_LYNIS}
  Reiniciar al terminar ......... ${REINICIAR}
  Respaldo de archivos .......... ${RESPALDO}

RESUMEN
if [[ "$CONFIRMAR" == "si" ]]; then
  read -rp "¿Aplicar el hardening? [s/N] " r
  [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado."; exit 0; }
fi
mkdir -p "$RESPALDO"

# =============================================================================
# 4. BASE: paquetes, kernel, contraseñas, cron, registros, AppArmor
#    (rol "base" de la plantilla del laboratorio)
# =============================================================================
seccion "Paquetes"
apt-get update -q
apt-get -y -q upgrade
apt-get -y -q install "${PAQUETES_BASE[@]}"
ok "Línea base instalada: ${PAQUETES_BASE[*]}"

# Se eliminan solo los que estén instalados.
A_QUITAR=()
for p in "${PAQUETES_PROHIBIDOS[@]}"; do
  if dpkg -s "$p" >/dev/null 2>&1; then A_QUITAR+=("$p"); fi
done
if [[ ${#A_QUITAR[@]} -gt 0 ]]; then
  apt-get -y -q purge "${A_QUITAR[@]}"
  ok "Eliminados: ${A_QUITAR[*]}"
else
  ok "No había servicios innecesarios instalados"
fi

seccion "Hora (chrony, CIS 2.3)"
# Servidores públicos del proyecto Debian. En una red propia, reemplazar por el NTP interno.
escribir /etc/chrony/chrony.conf 0644 <<'EOF'
# Generado por hardening-debian.sh
pool 2.debian.pool.ntp.org iburst
driftfile /var/lib/chrony/chrony.drift
makestep 1.0 3
rtcsync
keyfile /etc/chrony/chrony.keys
logdir /var/log/chrony
leapsectz right/UTC
EOF
systemctl enable --now chrony >/dev/null
systemctl restart chrony
ok "chrony configurado"

seccion "Módulos del kernel (CIS 1.1.1.x y 3.2.x)"
{
  echo "# Generado por hardening-debian.sh: módulos deshabilitados según CIS"
  for m in "${MODULOS_DESHABILITADOS[@]}"; do
    printf 'install %s /bin/false\nblacklist %s\n' "$m" "$m"
  done
} | escribir /etc/modprobe.d/cis.conf 0644
ok "Deshabilitados: ${MODULOS_DESHABILITADOS[*]}"

seccion "Parámetros de red y kernel (CIS 3.3.x, 1.5.x)"
escribir /etc/sysctl.d/60-cis.conf 0644 <<'EOF'
# Generado por hardening-debian.sh: parámetros de red y kernel según CIS
net.ipv4.ip_forward = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_syncookies = 1
net.ipv6.conf.all.forwarding = 0
net.ipv6.conf.all.accept_ra = 0
net.ipv6.conf.default.accept_ra = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
kernel.randomize_va_space = 2
kernel.yama.ptrace_scope = 1
kernel.dmesg_restrict = 1
fs.suid_dumpable = 0
EOF
sysctl --system >/dev/null
ok "sysctl aplicado"

seccion "Sin volcados de memoria (CIS 1.5.x)"
escribir /etc/security/limits.d/60-cis-core.conf 0644 <<'EOF'
* hard core 0
EOF
escribir /etc/systemd/coredump.conf.d/60-cis.conf 0644 <<'EOF'
[Coredump]
Storage=none
ProcessSizeMax=0
EOF
ok "Volcados de memoria deshabilitados"

seccion "Contraseñas (CIS 5.4.x)"
escribir /etc/security/pwquality.conf.d/60-cis.conf 0644 <<'EOF'
# Generado por hardening-debian.sh: calidad de contraseñas locales
minlen = 14
minclass = 4
maxrepeat = 3
maxsequence = 3
dictcheck = 1
usercheck = 1
enforcing = 1
enforce_for_root
EOF
# Vigencia y máscara por defecto (se aplica a las cuentas nuevas).
fijar_clave /etc/login.defs PASS_MAX_DAYS 365 $'\t'
fijar_clave /etc/login.defs PASS_MIN_DAYS 1 $'\t'
fijar_clave /etc/login.defs PASS_WARN_AGE 7 $'\t'
fijar_clave /etc/login.defs UMASK 027 $'\t'
fijar_clave /etc/login.defs ENCRYPT_METHOD YESCRYPT $'\t'
ok "pwquality y login.defs configurados"

seccion "Banners sin información del sistema (CIS 1.6.x)"
for f in /etc/issue /etc/issue.net /etc/motd; do
  printf '%s\n' "$BANNER_TEXTO" | escribir "$f" 0644
done
# El MOTD dinámico de Debian muestra la versión del kernel: se desactiva.
if [[ -e /etc/update-motd.d/10-uname ]]; then chmod 0644 /etc/update-motd.d/10-uname; fi
ok "Banners configurados"

seccion "Permisos de archivos de cuentas (CIS 7.1.x)"
chown root:root /etc/passwd /etc/group
chmod 0644 /etc/passwd /etc/group
chown root:shadow /etc/shadow /etc/gshadow
chmod 0640 /etc/shadow /etc/gshadow
ok "passwd, group, shadow y gshadow con permisos CIS"

seccion "cron solo para root (CIS 2.4.x)"
chmod 0600 /etc/crontab 2>/dev/null || true
for d in /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly /etc/cron.d; do
  if [[ -d "$d" ]]; then chmod 0700 "$d"; fi
done
printf 'root\n' | escribir /etc/cron.allow 0640
respaldar /etc/cron.deny; rm -f /etc/cron.deny
ok "Permisos de cron ajustados"

seccion "Registros persistentes (journald, CIS 6.1.x)"
escribir /etc/systemd/journald.conf.d/60-cis.conf 0644 <<'EOF'
[Journal]
Storage=persistent
Compress=yes
EOF
systemctl restart systemd-journald
ok "journald persistente y comprimido"

seccion "AppArmor y parámetros de arranque (CIS 1.3.x, 6.2.1.x)"
systemctl enable --now apparmor >/dev/null
escribir /etc/default/grub.d/99-cis.cfg 0644 <<'EOF'
# Generado por hardening-debian.sh: auditoría desde el arranque y AppArmor
GRUB_CMDLINE_LINUX="$GRUB_CMDLINE_LINUX audit=1 audit_backlog_limit=8192 apparmor=1 security=apparmor"
EOF
if command -v update-grub >/dev/null; then
  update-grub >/dev/null 2>&1 && ok "GRUB actualizado (se aplica al reiniciar)"
else
  aviso "No se encontró update-grub: los parámetros de arranque no se aplicaron."
fi

seccion "Actualizaciones automáticas de seguridad (CIS 1.2.x)"
escribir /etc/apt/apt.conf.d/20auto-upgrades 0644 <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
escribir /etc/apt/apt.conf.d/52hardening-unattended 0644 <<'EOF'
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF
ok "unattended-upgrades habilitado (sin reinicio automático)"

seccion "Cierre de sesión por inactividad (CIS 5.4.3.x)"
escribir /etc/profile.d/99-cis-timeout.sh 0644 <<'EOF'
# Cierra las sesiones de consola inactivas durante 15 minutos
TMOUT=900
readonly TMOUT
export TMOUT
EOF
ok "TMOUT=900"

# =============================================================================
# 5. PARTICIONES: opciones de montaje (rol "particiones")
# =============================================================================
seccion "Opciones de montaje (CIS 1.1.2.x)"
respaldar /etc/fstab

# Particiones separadas que ya existan: se les agregan las opciones CIS.
#   punto de montaje → opciones
declare -A MONTAJES=(
  ["/home"]="defaults,nodev,nosuid"
  ["/var"]="defaults,nodev,nosuid"
  ["/var/tmp"]="defaults,nodev,nosuid,noexec"
  ["/var/log"]="defaults,nodev,nosuid,noexec"
  ["/var/log/audit"]="defaults,nodev,nosuid,noexec"
)
for punto in "${!MONTAJES[@]}"; do
  if findmnt --fstab -n "$punto" >/dev/null 2>&1; then
    # Reemplaza la 4.ª columna (opciones) de la línea de ese punto de montaje.
    awk -v p="$punto" -v o="${MONTAJES[$punto]}" \
      '($2==p && $1 !~ /^#/){$4=o} {print}' /etc/fstab > /etc/fstab.nuevo
    mv /etc/fstab.nuevo /etc/fstab
    if mount -o remount "$punto"; then ok "$punto → ${MONTAJES[$punto]}"; else aviso "No se pudo volver a montar $punto (se aplica al reiniciar)"; fi
  fi
done

# /tmp: en Debian 13 es tmpfs (tmp.mount). Si no está en fstab, se ajusta el servicio.
if ! findmnt --fstab -n /tmp >/dev/null 2>&1; then
  escribir /etc/systemd/system/tmp.mount.d/60-cis.conf 0644 <<'EOF'
[Mount]
Options=mode=1777,strictatime,nosuid,nodev,noexec,size=50%%
EOF
  systemctl daemon-reload
  systemctl enable tmp.mount >/dev/null 2>&1 || true
  mount -o remount,nosuid,nodev,noexec /tmp 2>/dev/null || systemctl restart tmp.mount
  ok "/tmp en tmpfs con nodev,nosuid,noexec"
fi

# /dev/shm con nodev,nosuid,noexec
if ! grep -Eq '^[^#]*[[:space:]]/dev/shm[[:space:]]' /etc/fstab; then
  echo "tmpfs /dev/shm tmpfs defaults,nodev,nosuid,noexec 0 0" >> /etc/fstab
fi
systemctl daemon-reload
mount -o remount,nodev,nosuid,noexec /dev/shm
ok "/dev/shm con nodev,nosuid,noexec"

# Con /tmp en noexec, apt no puede ejecutar los scripts de debconf allí.
mkdir -p /var/lib/apt/plantillas-tmp && chmod 0700 /var/lib/apt/plantillas-tmp
escribir /etc/apt/apt.conf.d/50hardening-tmp-noexec 0644 <<'EOF'
APT::ExtractTemplates::TempDir "/var/lib/apt/plantillas-tmp";
EOF
ok "apt extrae los scripts de debconf fuera de /tmp"

# =============================================================================
# 6. FIREWALL LOCAL: nftables con denegación por defecto (rol "firewall_local")
# =============================================================================
seccion "Firewall local (nftables, CIS 4.x)"
escribir /etc/nftables.conf.nuevo 0600 <<EOF
#!/usr/sbin/nft -f
# Generado por hardening-debian.sh. Usa una tabla propia: no borra las de otros programas.

table inet filtro_local
delete table inet filtro_local

table inet filtro_local {
  chain entrada {
    type filter hook input priority filter; policy drop;

    ct state established,related accept
    ct state invalid drop

    iif "lo" accept
    ip saddr 127.0.0.0/8 iif != "lo" drop          comment "CIS: loopback falsificado"
    ip6 saddr ::1 iif != "lo" drop

    icmp type { echo-request, destination-unreachable, time-exceeded } limit rate 10/second accept
    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert, echo-request, destination-unreachable, packet-too-big, time-exceeded } accept

    ip saddr { ${ORIGENES_SSH} } tcp dport 22 accept   comment "SSH de administracion"

    limit rate 5/minute log prefix "nft-entrada-drop: "
  }

  chain reenvio {
    type filter hook forward priority filter; policy drop;
  }

  chain salida {
    type filter hook output priority filter; policy accept;
  }
}
EOF
# Se valida antes de reemplazar: un error de sintaxis no deja el equipo sin red.
nft -c -f /etc/nftables.conf.nuevo || { rm -f /etc/nftables.conf.nuevo; error "Reglas de nftables inválidas (revisá --ssh-desde)."; }
respaldar /etc/nftables.conf
mv /etc/nftables.conf.nuevo /etc/nftables.conf
systemctl enable nftables >/dev/null
nft -f /etc/nftables.conf
ok "nftables activo: entrada denegada salvo SSH desde ${ORIGENES_SSH}"

# =============================================================================
# 7. AUDITORÍA: auditd con reglas CIS (rol "auditoria")
# =============================================================================
seccion "auditd (CIS 6.2.x)"
fijar_clave /etc/audit/auditd.conf max_log_file 8 " = "
fijar_clave /etc/audit/auditd.conf num_logs 5 " = "
fijar_clave /etc/audit/auditd.conf max_log_file_action rotate " = "
fijar_clave /etc/audit/auditd.conf space_left_action syslog " = "
fijar_clave /etc/audit/auditd.conf admin_space_left_action suspend " = "
fijar_clave /etc/audit/auditd.conf disk_full_action suspend " = "
fijar_clave /etc/audit/auditd.conf disk_error_action syslog " = "
fijar_clave /etc/audit/auditd.conf log_group adm " = "

escribir /etc/audit/rules.d/50-cis.rules 0640 <<'EOF'
## Generado por hardening-debian.sh. Base: CIS Debian Linux 13, sección de auditd.
-D
-b 8192
-f 1
--backlog_wait_time 60000
## Ignorar reglas sobre archivos que no existen en este equipo
-i

## Cambios de fecha y hora
-a always,exit -F arch=b64 -S adjtimex,settimeofday,clock_settime -k cambio_hora
-a always,exit -F arch=b32 -S adjtimex,settimeofday,clock_settime -k cambio_hora
-w /etc/localtime -p wa -k cambio_hora

## Identidad (cuentas, grupos, PAM)
-w /etc/group -p wa -k identidad
-w /etc/passwd -p wa -k identidad
-w /etc/gshadow -p wa -k identidad
-w /etc/shadow -p wa -k identidad
-w /etc/security/opasswd -p wa -k identidad
-w /etc/nsswitch.conf -p wa -k identidad
-w /etc/pam.d/ -p wa -k identidad

## Entorno de red y firewall
-a always,exit -F arch=b64 -S sethostname,setdomainname -k entorno_red
-w /etc/issue -p wa -k entorno_red
-w /etc/issue.net -p wa -k entorno_red
-w /etc/hosts -p wa -k entorno_red
-w /etc/network/ -p wa -k entorno_red
-w /etc/nftables.conf -p wa -k firewall

## Control de acceso obligatorio (AppArmor)
-w /etc/apparmor/ -p wa -k mac
-w /etc/apparmor.d/ -p wa -k mac

## Inicios de sesión y sesiones (Debian 13 usa lastlog2 y wtmpdb)
-w /var/lib/lastlog/ -p wa -k logins
-w /var/lib/wtmpdb/ -p wa -k sesion
-w /var/run/faillock -p wa -k logins
-w /var/run/utmp -p wa -k sesion
-w /var/log/wtmp -p wa -k sesion
-w /var/log/btmp -p wa -k sesion

## Cambios de permisos
-a always,exit -F arch=b64 -S chmod,fchmod,fchmodat -F auid>=1000 -F auid!=unset -k permisos
-a always,exit -F arch=b64 -S chown,fchown,lchown,fchownat -F auid>=1000 -F auid!=unset -k permisos
-a always,exit -F arch=b64 -S setxattr,lsetxattr,fsetxattr,removexattr,lremovexattr,fremovexattr -F auid>=1000 -F auid!=unset -k permisos

## Accesos denegados a archivos
-a always,exit -F arch=b64 -S creat,open,openat,truncate,ftruncate -F exit=-EACCES -F auid>=1000 -F auid!=unset -k acceso
-a always,exit -F arch=b64 -S creat,open,openat,truncate,ftruncate -F exit=-EPERM -F auid>=1000 -F auid!=unset -k acceso

## Montajes y borrados
-a always,exit -F arch=b64 -S mount -F auid>=1000 -F auid!=unset -k montajes
-a always,exit -F arch=b64 -S unlink,unlinkat,rename,renameat -F auid>=1000 -F auid!=unset -k borrados

## sudo
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers
-w /var/log/sudo.log -p wa -k sudo_log

## Módulos del kernel
-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k modulos
-w /usr/bin/kmod -p x -k modulos

## Manipulación de controles de defensa
-w /usr/sbin/auditctl -p x -k controles_defensa
-w /usr/sbin/nft -p x -k controles_defensa

## Todos los comandos ejecutados por personas
-a always,exit -F arch=b64 -S execve -F auid>=1000 -F auid!=unset -k comandos
-a always,exit -F arch=b32 -S execve -F auid>=1000 -F auid!=unset -k comandos
EOF

# Programas con setuid/setgid de este equipo: cada ejecución queda auditada.
{
  echo "## Generado por hardening-debian.sh: ejecución de programas con privilegios (setuid/setgid)"
  find / -xdev \( -perm -4000 -o -perm -2000 \) -type f 2>/dev/null | sort | while read -r p; do
    echo "-a always,exit -F path=${p} -F perm=x -F auid>=1000 -F auid!=unset -k privilegiados"
  done
} | escribir /etc/audit/rules.d/51-privilegiados.rules 0640

if [[ "$AUDITORIA_INMUTABLE" == "si" ]]; then
  # Con -e 2 ni root puede cambiar o desactivar las reglas sin reiniciar.
  escribir /etc/audit/rules.d/99-inmutable.rules 0640 <<'EOF'
## Configuración inmutable: para cambiar las reglas hay que reiniciar (CIS)
-e 2
EOF
else
  respaldar /etc/audit/rules.d/99-inmutable.rules; rm -f /etc/audit/rules.d/99-inmutable.rules
fi
systemctl enable auditd >/dev/null
service auditd restart >/dev/null 2>&1 || true
augenrules --load >/dev/null 2>&1 || aviso "Las reglas de auditd se aplican completas al reiniciar."
ok "auditd configurado ($(cat /etc/audit/rules.d/*.rules | grep -c '^-[aw]') reglas)"

# =============================================================================
# 8. ACCESO SEGURO: SSH, sudo, su, root (rol "acceso_seguro")
# =============================================================================
seccion "Acceso seguro (CIS 5.1.x – 5.3.x)"
# Solo los miembros de ssh-local pueden entrar por SSH.
getent group ssh-local >/dev/null || groupadd --system ssh-local
usermod -aG ssh-local "$USUARIO"
ok "'$USUARIO' agregado al grupo ssh-local"

if [[ "$PERMITIR_CONTRASENA_SSH" == "si" ]]; then AUTH_CONTRASENA="yes"; else AUTH_CONTRASENA="no"; fi

# En sshd vale el primer valor que encuentra: este archivo se lee antes que sshd_config.
escribir /etc/ssh/sshd_config.d/00-cis.conf 0600 <<EOF
# Generado por hardening-debian.sh. Se lee antes que los demás archivos de sshd.
LogLevel VERBOSE
PermitRootLogin no
PasswordAuthentication ${AUTH_CONTRASENA}
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PubkeyAuthentication yes
HostbasedAuthentication no
IgnoreRhosts yes
PermitUserEnvironment no
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
MaxAuthTries 4
MaxSessions 10
MaxStartups 10:30:60
LoginGraceTime 60
ClientAliveInterval 300
ClientAliveCountMax 3
Banner /etc/issue.net
AllowGroups ssh-local

# Intercambio de claves con algoritmos híbridos post-cuánticos primero (OpenSSH 10)
KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group16-sha512,diffie-hellman-group18-sha512
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,hmac-sha2-512,hmac-sha2-256
EOF
chmod 600 /etc/ssh/sshd_config /etc/ssh/ssh_host_*_key
chmod 644 /etc/ssh/ssh_host_*_key.pub
# Se valida antes de recargar: si falla, se quita el archivo y no se pierde el acceso.
if sshd -t; then
  systemctl reload ssh
  ok "SSH endurecido (contraseña: ${AUTH_CONTRASENA}, solo grupo ssh-local)"
else
  rm -f /etc/ssh/sshd_config.d/00-cis.conf
  error "La configuración de SSH no es válida; se dejó la anterior."
fi

# sudo con terminal propia, registro y tiempo de validez acotado.
escribir /etc/sudoers.d/00-cis.nuevo 0440 <<'EOF'
Defaults use_pty
Defaults logfile="/var/log/sudo.log"
Defaults timestamp_timeout=15
EOF
if visudo -cf /etc/sudoers.d/00-cis.nuevo >/dev/null; then
  mv /etc/sudoers.d/00-cis.nuevo /etc/sudoers.d/00-cis
  ok "sudo: use_pty, registro en /var/log/sudo.log, 15 min"
else
  rm -f /etc/sudoers.d/00-cis.nuevo; aviso "No se aplicó la configuración de sudo (visudo la rechazó)."
fi

# su solo para el grupo sugroup, que queda vacío (nadie usa su; se usa sudo).
getent group sugroup >/dev/null || groupadd --system sugroup
respaldar /etc/pam.d/su
if grep -Eq '^[#[:space:]]*auth[[:space:]]+required[[:space:]]+pam_wheel.so' /etc/pam.d/su; then
  sed -i -E 's|^[#[:space:]]*auth[[:space:]]+required[[:space:]]+pam_wheel.so.*|auth       required   pam_wheel.so use_uid group=sugroup|' /etc/pam.d/su
else
  sed -i -E '/^auth[[:space:]]+sufficient[[:space:]]+pam_rootok.so/a auth       required   pam_wheel.so use_uid group=sugroup' /etc/pam.d/su
fi
ok "su restringido al grupo vacío sugroup"

# root sin contraseña utilizable: la administración se hace con sudo.
passwd -l root >/dev/null
ok "Cuenta root bloqueada"

# =============================================================================
# 9. EXTRAS PARA LYNIS (opcional, no forma parte de la plantilla del laboratorio)
# =============================================================================
if [[ "$EXTRAS_LYNIS" == "si" ]]; then
  seccion "Extras recomendados por Lynis"
  apt-get -y -q install libpam-tmpdir apt-listchanges needrestart debsums \
    apt-show-versions acct sysstat rkhunter aide aide-common
  ok "Herramientas instaladas (tmpdir por usuario, verificación de paquetes, contabilidad de procesos, rkhunter, AIDE)"

  systemctl enable --now acct >/dev/null 2>&1 || true
  fijar_clave /etc/default/sysstat ENABLED '"true"' "="
  systemctl enable --now sysstat >/dev/null 2>&1 || true

  # Parámetros de kernel adicionales que Lynis sugiere (KRNL-6000).
  escribir /etc/sysctl.d/61-extras-lynis.conf 0644 <<'EOF'
# Generado por hardening-debian.sh (--extras-lynis)
kernel.kptr_restrict = 2
kernel.sysrq = 0
kernel.core_uses_pid = 1
kernel.perf_event_paranoid = 3
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
dev.tty.ldisc_autoload = 0
fs.protected_fifos = 2
fs.protected_regular = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
EOF
  sysctl --system >/dev/null

  # SSH: valores más estrictos que sugiere Lynis (SSH-7408). Se lee antes que 00-cis.conf.
  escribir /etc/ssh/sshd_config.d/00-aa-extras-lynis.conf 0600 <<'EOF'
# Generado por hardening-debian.sh (--extras-lynis)
MaxAuthTries 3
MaxSessions 2
ClientAliveCountMax 2
TCPKeepAlive no
Compression no
EOF
  if sshd -t; then systemctl reload ssh; else rm -f /etc/ssh/sshd_config.d/00-aa-extras-lynis.conf; aviso "Extras de SSH no aplicados."; fi

  # Compiladores solo para root (HRDN-7222).
  for c in /usr/bin/gcc* /usr/bin/cc /usr/bin/g++* /usr/bin/as /usr/bin/x86_64-linux-gnu-gcc*; do
    if [[ -f "$c" && ! -L "$c" ]]; then chmod o-rx "$c"; fi
  done

  # Base de datos de rkhunter y de AIDE (AIDE tarda varios minutos).
  rkhunter --propupd >/dev/null 2>&1 || true
  info "Inicializando AIDE (puede tardar varios minutos)..."
  aideinit -y -f >/dev/null 2>&1 || aviso "AIDE no se pudo inicializar; ejecutá 'sudo aideinit' más tarde."
  ok "Extras aplicados"
fi

# =============================================================================
# 10. Final
# =============================================================================
seccion "Listo"
ok "Hardening aplicado. Registro: ${REGISTRO}. Respaldo: ${RESPALDO}"
cat <<FIN

  ANTES DE CERRAR ESTA SESIÓN: abrí otra terminal y comprobá que entrás por SSH
  como '${USUARIO}'. Si no podés, usá la consola de VirtualBox o la instantánea.

  Falta un REINICIO para aplicar: parámetros de arranque (auditoría y AppArmor)
  y las reglas inmutables de auditd.

  Después del reinicio, medí otra vez con:  sudo ./scripts/lynis-medir.sh despues

FIN

if [[ "$REINICIAR" == "si" ]]; then
  info "Reiniciando en 10 segundos (Ctrl+C para cancelar)..."
  sleep 10
  systemctl reboot
fi
