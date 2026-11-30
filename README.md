# Hardening de Debian 13 con medición Lynis (antes y después)

Un script de bash que endurece un servidor **Debian 13 "trixie"** recién instalado, siguiendo el **CIS Benchmark para Debian Linux 13**. Incluye dos scripts más para medir el resultado con **[Lynis](https://cisofy.com/lynis/)**: se ejecuta una auditoría **antes**, se aplica el hardening, se ejecuta otra **después**, y se comparan los puntajes.

Es la versión autónoma de la plantilla de hardening usada en el servidor `srv-deb01` del obligatorio de **Seguridad en Redes y Datos 2026**. Aplica los mismos controles, pero **sin Ansible y sin ninguna dependencia del laboratorio**: no enrola el equipo en FreeIPA, no instala el agente de Wazuh, y no usa direcciones ni servidores propios. Funciona en cualquier Debian 13, por ejemplo en una máquina virtual de VirtualBox sobre Windows.

> ⚠️ **Advertencia.** El script cambia la configuración de SSH, del firewall, de sudo y de las cuentas. Usalo en una máquina de pruebas, y **sacá una instantánea (snapshot) antes**. No lo apliques en un servidor en producción sin revisarlo.

---

## Contenido

| Archivo | Para qué |
|---|---|
| `hardening-debian.sh` | Aplica el hardening (CIS Debian 13) |
| `scripts/lynis-medir.sh` | Ejecuta Lynis y guarda el resultado en `reportes/` |
| `scripts/lynis-comparar.sh` | Compara la medición "antes" con la "despues" |
| `reportes/` | Donde quedan las mediciones; no se suben a GitHub (`.gitignore`) |
| `.gitattributes` | Obliga a usar finales de línea de Linux (LF) en los scripts |

---

## 1. Preparar la máquina virtual (VirtualBox en Windows)

1. Descargá la imagen **Debian 13 netinst amd64** desde [debian.org](https://www.debian.org/distrib/netinst).
2. En VirtualBox, **Nueva**: tipo *Linux*, versión *Debian (64-bit)*. Con **2 CPU, 2 GB de RAM y 20 GB de disco** alcanza.
3. En **Red → Adaptador 1**, dejá **NAT** y agregá un reenvío de puertos en **Avanzadas → Reenvío de puertos**:

   | Nombre | Protocolo | IP anfitrión | Puerto anfitrión | Puerto invitado |
   |---|---|---|---|---|
   | ssh | TCP | 127.0.0.1 | 2222 | 22 |

4. Instalá Debian con estas opciones:
   - **Contraseña de root: dejala vacía.** Así el instalador agrega tu usuario al grupo `sudo`, que es lo que necesita el script.
   - **Selección de programas:** marcá **solo** *servidor SSH* y *utilidades estándar del sistema*. Sin entorno de escritorio.
   - **Particiones:** "todo en una partición" sirve. Si creás `/home`, `/var` y `/var/log` por separado, el script también las endurece y Lynis suma puntos.
5. Al terminar, conectate desde **PowerShell** en Windows:
   ```powershell
   ssh -p 2222 tuusuario@127.0.0.1
   ```

### Clave SSH (recomendado)

Con una clave, el script desactiva el inicio de sesión por contraseña. Si no hay clave, lo deja activo para que no pierdas el acceso. En PowerShell:
```powershell
ssh-keygen -t ed25519
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh -p 2222 tuusuario@127.0.0.1 "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
ssh -p 2222 tuusuario@127.0.0.1      # tiene que entrar sin pedir contraseña
```

### Instantánea

En VirtualBox, con la VM apagada o encendida: **Instantáneas → Tomar**, con un nombre como `recien-instalada`. Sirve para volver atrás y repetir la prueba.

---

## 2. Subir este repositorio a GitHub desde Windows

1. Instalá [Git para Windows](https://git-scm.com/download/win), con las opciones por defecto.
2. En [github.com](https://github.com), **New repository** → nombre `hardening-debian13` → **sin** README, `.gitignore` ni licencia (ya vienen acá) → **Create repository**.
3. En **PowerShell**, dentro de la carpeta con estos archivos:
   ```powershell
   git init -b main
   git add .gitattributes
   git add .
   # Windows no guarda el permiso de ejecución: se marca en git para que llegue a Linux
   git update-index --chmod=+x hardening-debian.sh scripts/lynis-medir.sh scripts/lynis-comparar.sh
   git commit -m "Hardening de Debian 13 con medición Lynis"
   git remote add origin https://github.com/TU_USUARIO/hardening-debian13.git
   git push -u origin main
   ```
   La primera vez, `git push` abre el navegador para iniciar sesión en GitHub.

> **Finales de línea.** `.gitattributes` hace que los scripts lleguen a Linux con finales LF, aunque los edites en Windows. Si un script se guarda con finales de Windows (CRLF), en Debian falla con `/usr/bin/env: 'bash\r': No such file or directory`. En VS Code, abajo a la derecha tiene que decir **LF**.

---

## 3. Descargar en Debian

En la VM, como tu usuario y no como root. Trabajá en tu carpeta personal, **no en `/tmp`**: el hardening monta `/tmp` sin permiso de ejecución.

**Opción A, con git:**
```bash
sudo apt update && sudo apt install -y git
cd ~
git clone https://github.com/TU_USUARIO/hardening-debian13.git
cd hardening-debian13
```

**Opción B, sin git:**
```bash
cd ~
wget https://github.com/TU_USUARIO/hardening-debian13/archive/refs/heads/main.tar.gz
tar xzf main.tar.gz && cd hardening-debian13-main
chmod +x hardening-debian.sh scripts/*.sh
```

---

## 4. Medir, endurecer y volver a medir

```bash
# 1) Medición ANTES
sudo ./scripts/lynis-medir.sh antes

# 2) Hardening (con NAT de VirtualBox, el SSH llega desde 10.0.2.2)
sudo ./hardening-debian.sh --ssh-desde 10.0.2.2

# 3) Antes de cerrar la sesión, en OTRA ventana de PowerShell, comprobá que entrás:
#    ssh -p 2222 tuusuario@127.0.0.1

# 4) Reiniciar (aplica los parámetros de arranque y las reglas inmutables de auditd)
sudo reboot

# 5) Medición DESPUÉS
cd ~/hardening-debian13
sudo ./scripts/lynis-medir.sh despues

# 6) Comparación
./scripts/lynis-comparar.sh
```

La comparación muestra algo como:
```
  Hardening index:  6x  →  8x   (diferencia: +nn)
  Advertencias:     n   →  n
  Sugerencias:      nn  →  nn
```
y guarda un detalle en `reportes/comparacion-<fecha>.md`, con las sugerencias resueltas y las que siguen pendientes. El puntaje exacto depende de la versión de Lynis y de cómo se instaló Debian.

**Para que la comparación sea válida:** usá la **misma versión de Lynis** en las dos mediciones (el script la instala desde los repositorios de Debian y la muestra al empezar), y no cambies nada en la VM entre la medición "antes" y el hardening.

---

## 5. Opciones del script

```
sudo ./hardening-debian.sh [opciones]
```

| Opción | Efecto |
|---|---|
| `--ssh-desde CIDR[,CIDR...]` | Orígenes desde los que el firewall permite SSH. Con **NAT** de VirtualBox: `10.0.2.2`. Con **adaptador puente**: tu red, por ejemplo `192.168.1.0/24`. Si se omite, permite cualquier IPv4 (con aviso) |
| `--usuario NOMBRE` | Usuario que conserva el acceso por SSH. Por defecto, el que ejecutó `sudo` |
| `--permitir-contrasena-ssh` | Mantiene el login SSH con contraseña. Se activa solo si el usuario no tiene clave |
| `--sin-auditoria-inmutable` | No bloquea las reglas de auditd. Sin esta opción se aplica `-e 2`: para cambiarlas hay que reiniciar |
| `--extras-lynis` | Agrega controles **que no están en la plantilla del laboratorio** y que suben el puntaje de Lynis (sección 7) |
| `--reiniciar` | Reinicia al terminar |
| `--si` | No pide confirmación |
| `--ayuda` | Muestra la ayuda |

El script se puede volver a ejecutar sin problema: escribe archivos de configuración completos en lugar de agregar líneas. Todo lo que muestra queda en `/var/log/hardening-debian.log`, y una copia de cada archivo que modifica queda en `/root/hardening-respaldo-<fecha>/`.

---

## 6. Qué hace

| Control | CIS Debian 13 | Cómo |
|---|---|---|
| Actualización completa y actualizaciones automáticas de seguridad | 1.2.x | `apt upgrade` + `unattended-upgrades`, sin reinicio automático |
| Módulos de sistemas de archivos y de red deshabilitados | 1.1.1.x, 3.2.x | `/etc/modprobe.d/cis.conf` (cramfs, hfs, usb-storage, dccp, sctp, etc.) |
| Opciones de montaje | 1.1.2.x | `/tmp` y `/dev/shm` con `nodev,nosuid,noexec`; particiones separadas existentes endurecidas |
| AppArmor activo desde el arranque | 1.3.x | Servicio habilitado + parámetros de GRUB |
| Sin volcados de memoria | 1.5.x | `limits.d` y `systemd-coredump` |
| Banners sin información del sistema | 1.6.x | `/etc/issue`, `/etc/issue.net`, `/etc/motd` |
| Servicios innecesarios eliminados | 2.x | telnet, rsh, ftp, avahi, cups, rpcbind, snmpd, samba, etc. (solo si están) |
| Sincronización horaria | 2.3.x | chrony con `2.debian.pool.ntp.org` |
| cron solo para root | 2.4.x | Permisos de `/etc/cron*` y `cron.allow` |
| Parámetros de red y kernel | 3.3.x | `/etc/sysctl.d/60-cis.conf` (sin redirects ni source route, rp_filter, ASLR, etc.) |
| Firewall local con denegación por defecto | 4.x | nftables: entrada denegada salvo SSH desde los orígenes indicados |
| SSH endurecido | 5.1.x | Sin root, solo grupo `ssh-local`, clave (si existe), algoritmos modernos incluidos los post-cuánticos, banner, tiempos |
| sudo y su | 5.2.x, 5.3.x | sudo con `use_pty`, registro y 15 min; `su` restringido a un grupo vacío; root bloqueado |
| Calidad y vigencia de contraseñas | 5.4.x | `pwquality` (14 caracteres, 4 clases), `login.defs` (365 días, UMASK 027, yescrypt) |
| Cierre de sesión por inactividad | 5.4.3.x | `TMOUT=900` |
| Registros persistentes | 6.1.x | journald persistente y comprimido |
| Auditoría | 6.2.x | auditd con reglas CIS (identidad, red, sudo, permisos, módulos, comandos, programas setuid) e inmutable |
| Permisos de archivos de cuentas | 7.1.x | passwd, group, shadow, gshadow |

### Diferencias con la plantilla del laboratorio

| En el laboratorio (Ansible) | En este repositorio |
|---|---|
| Enrolamiento en FreeIPA y cuentas `js-*` en `AllowGroups` | No se hace. Solo el grupo local `ssh-local` |
| Agente de Wazuh y regla de auditoría sobre `/var/ossec` | No se instala |
| Hora desde pfSense | Servidores públicos de Debian |
| SSH solo desde hv01 y js01 | Desde los orígenes de `--ssh-desde` |
| Cuenta `ansible` con sudo sin contraseña | No existe: se usa tu usuario con `sudo` |

---

## 7. Extras para Lynis (`--extras-lynis`)

Son recomendaciones que Lynis puntúa y que **no forman parte** de la plantilla del laboratorio. Sirven para mostrar cuánto más puede subir el puntaje:

- **Paquetes:** `libpam-tmpdir`, `apt-listchanges`, `needrestart`, `debsums`, `apt-show-versions`, `acct` (contabilidad de procesos), `sysstat`, `rkhunter` (detección de rootkits) y `aide` (integridad de archivos; la inicialización tarda varios minutos).
- **Parámetros de kernel adicionales:** `kptr_restrict`, `sysrq`, `unprivileged_bpf_disabled`, `protected_fifos`, etc.
- **SSH más estricto:** `MaxAuthTries 3`, `MaxSessions 2`, `TCPKeepAlive no`, `Compression no`.
- **Compiladores solo para root.**

Para medir el efecto por separado: `antes` → hardening sin extras → `despues` → hardening con `--extras-lynis` → `sudo ./scripts/lynis-medir.sh extras` → `./scripts/lynis-comparar.sh reportes/lynis-despues-*.dat reportes/lynis-extras-*.dat`.

---

## 8. Sugerencias de Lynis que van a quedar

Algunas sugerencias no se resuelven a propósito, porque no aplican a una VM de pruebas o requieren decisiones de cada instalación:

- **Contraseña en GRUB** (`BOOT-5122`): protege el menú de arranque, pero hay que escribirla en cada cambio del arranque.
- **Particiones separadas** (`FILE-6310`): se decide al instalar Debian.
- **Malware y rootkits** (`HRDN-7230`) e **integridad de archivos** (`FINT-4350`): se resuelven con `--extras-lynis`.
- **Envío de registros a un servidor central** (`LOGG-2154`): en el laboratorio lo hace Wazuh.

---

## 9. Problemas frecuentes

| Síntoma | Causa | Solución |
|---|---|---|
| `/usr/bin/env: 'bash\r': No such file or directory` | El script tiene finales de línea de Windows (CRLF) | En Debian: `sed -i 's/\r$//' hardening-debian.sh scripts/*.sh`. Para que no vuelva a pasar, revisá que `.gitattributes` esté en el repositorio |
| `Permission denied` al ejecutar `./hardening-debian.sh` | Falta el permiso de ejecución | `chmod +x hardening-debian.sh scripts/*.sh`, o el `git update-index --chmod=+x` de la sección 2 |
| `no está en el grupo sudo` | Se definió contraseña de root al instalar | Como root: `usermod -aG sudo tuusuario`, cerrá la sesión y volvé a entrar |
| No puedo entrar por SSH después del hardening | El origen no está en `--ssh-desde`, o el usuario no tiene clave | Entrá por la **consola de VirtualBox** y revisá `sudo nft list ruleset` y `sudo sshd -T \| grep -iE 'allowgroups\|passwordauth'`. Volvé a ejecutar el script con el origen correcto, o restaurá la instantánea |
| Con adaptador **puente**, SSH no responde | `--ssh-desde 10.0.2.2` solo sirve con NAT | Ejecutá de nuevo con tu red: `--ssh-desde 192.168.1.0/24` |
| `Can't exec "/tmp/...": Permission denied` al instalar paquetes | `/tmp` está montado con `noexec` | El script ya lo resuelve. Si aparece con otro programa, ejecutalo desde otra carpeta |
| La sesión se cierra sola | `TMOUT=900`: 15 minutos sin actividad | Es un control CIS. Volvé a entrar |
| `auditctl -s` muestra `enabled 1` | Falta reiniciar | `sudo reboot`; después tiene que mostrar `enabled 2` |
| No puedo usar `su` | Está restringido a propósito | Usá `sudo -i` |

## 10. Volver atrás

- **Lo más simple:** restaurar la instantánea de VirtualBox `recien-instalada`.
- **Archivo por archivo:** las copias originales están en `/root/hardening-respaldo-<fecha>/`, con la misma ruta que tenían. Por ejemplo, `/root/hardening-respaldo-20261130-140000/etc/login.defs`.

## Referencias

- [CIS Benchmark – Debian Linux](https://www.cisecurity.org/benchmark/debian_linux)
- [Lynis](https://cisofy.com/lynis/) · [Controles de Lynis](https://cisofy.com/lynis/controls/)
