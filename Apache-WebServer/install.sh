#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Apache-WebServer - Script de instalación automatizada e idempotente
# Compatible con Amazon Linux 2023 (incluyendo 2023.12.20261127) y Debian/Ubuntu.
# ==============================================================================

# Texto por defecto mostrado en la página web.
# Puedes cambiarlo aquí, mediante la variable SERVER_NAME o pasando un argumento:
#   sudo SERVER_NAME="Servidor 2" ./install.sh
#   sudo ./install.sh "Servidor 2"
DEFAULT_SERVER_NAME="Servidor 1"
CLI_SERVER_NAME=""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_HTML="${SCRIPT_DIR}/index.html"
WEB_ROOT="/var/www/html"
TARGET_HTML="${WEB_ROOT}/index.html"

# Variables dependientes de la distribución (se rellenan en check_os)
OS_FAMILY=""
APACHE_PKG=""
APACHE_SERVICE=""
APACHE_PROC=""

# Debian/Ubuntu
APACHE2_PORTS_CONF="/etc/apache2/ports.conf"
APACHE2_SITE_NAME="apache-webserver.conf"
APACHE2_SITE_AVAIL="/etc/apache2/sites-available/${APACHE2_SITE_NAME}"
APACHE2_GLOBAL_CONF_NAME="apache-webserver-servername.conf"
APACHE2_GLOBAL_CONF="/etc/apache2/conf-available/${APACHE2_GLOBAL_CONF_NAME}"

# Amazon Linux 2023
HTTPD_MAIN_CONF="/etc/httpd/conf/httpd.conf"
HTTPD_SITE_CONF="/etc/httpd/conf.d/apache-webserver.conf"
HTTPD_SERVERNAME_CONF="/etc/httpd/conf.d/apache-webserver-servername.conf"

# Colores (solo si la salida es una terminal interactiva)
if [[ -t 1 ]]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    NC='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    NC=''
fi

info()    { printf "${BLUE}[INFO]${NC} %s\n" "$*"; }
success() { printf "${GREEN}[OK]${NC} %s\n" "$*"; }
warn()    { printf "${YELLOW}[AVISO]${NC} %s\n" "$*"; }
error()   { printf "${RED}[ERROR]${NC} %s\n" "$*" >&2; }

usage() {
    cat <<EOF
Uso: sudo ./install.sh [OPCIONES] [TEXTO_SERVIDOR]

Instala, configura e inicia Apache escuchando en 0.0.0.0:80 (HTTP).
Compatible con Amazon Linux 2023 y distribuciones basadas en Debian/Ubuntu.

Opciones:
  -n, --name TEXTO   Texto mostrado en la página web (por defecto: "${DEFAULT_SERVER_NAME}")
  -h, --help         Muestra esta ayuda y termina

Ejemplos:
  sudo ./install.sh
  sudo ./install.sh "Servidor 2"
  sudo ./install.sh --name "Servidor 3"
  sudo SERVER_NAME="Servidor 2" ./install.sh
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            -n|--name)
                if [[ $# -lt 2 || -z "${2}" ]]; then
                    error "La opción $1 requiere un texto no vacío."
                    exit 1
                fi
                CLI_SERVER_NAME="$2"
                shift 2
                ;;
            -*)
                error "Opción desconocida: $1"
                usage
                exit 1
                ;;
            *)
                if [[ -n "$CLI_SERVER_NAME" ]]; then
                    error "Se especificaron múltiples textos de servidor."
                    exit 1
                fi
                CLI_SERVER_NAME="$1"
                shift
                ;;
        esac
    done
}

check_os() {
    if [[ "$(uname -s)" != "Linux" ]]; then
        error "Este script solo es compatible con sistemas Linux."
        exit 1
    fi

    if [[ ! -f /etc/os-release ]]; then
        error "No se encontró /etc/os-release. No se puede verificar la distribución."
        exit 1
    fi

    # shellcheck disable=SC1091
    source /etc/os-release
    local id_lower="${ID:-}"
    local id_like_lower="${ID_LIKE:-}"

    if [[ "$id_lower" == "amzn" ]]; then
        if ! command -v dnf >/dev/null 2>&1; then
            error "Se detectó Amazon Linux, pero no se encontró 'dnf' (requerido para Amazon Linux 2023)."
            exit 1
        fi
        OS_FAMILY="amzn"
        APACHE_PKG="httpd"
        APACHE_SERVICE="httpd"
        APACHE_PROC="httpd"
    elif [[ "$id_lower" == "debian" || "$id_lower" == "ubuntu" || "$id_like_lower" == *"debian"* || "$id_like_lower" == *"ubuntu"* ]]; then
        if ! command -v apt-get >/dev/null 2>&1; then
            error "No se encontró 'apt-get' en el sistema Debian/Ubuntu."
            exit 1
        fi
        OS_FAMILY="debian"
        APACHE_PKG="apache2"
        APACHE_SERVICE="apache2"
        APACHE_PROC="apache2"
    else
        error "Distribución no compatible (${PRETTY_NAME:-desconocida}). Se requiere Amazon Linux 2023, Debian o Ubuntu."
        exit 1
    fi

    success "Sistema compatible detectado: ${PRETTY_NAME:-Linux} (familia: ${OS_FAMILY})"
}

check_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        error "Este script debe ejecutarse con permisos de administrador (root)."
        echo "Ejecuta: sudo $0" >&2
        exit 1
    fi
    success "Permisos de administrador verificados."
}

check_source_files() {
    if [[ ! -f "$SOURCE_HTML" ]]; then
        error "No se encontró el archivo '${SOURCE_HTML}'."
        exit 1
    fi
}

get_port_80_listeners() {
    if command -v ss >/dev/null 2>&1; then
        ss -tlnp 2>/dev/null | awk '$1 == "LISTEN" && $4 ~ /:80$/ {print}'
    elif command -v lsof >/dev/null 2>&1; then
        lsof -nP -iTCP:80 -sTCP:LISTEN 2>/dev/null | tail -n +2
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tlnp 2>/dev/null | awk '$4 ~ /:80$/ && $6 == "LISTEN" {print}'
    else
        return 0
    fi
}

check_port_80_conflict() {
    local listeners
    listeners="$(get_port_80_listeners || true)"

    if [[ -z "$listeners" ]]; then
        success "Puerto TCP 80 disponible."
        return 0
    fi

    # Ignorar si el único proceso usando el puerto 80 es el propio Apache (httpd o apache2)
    local non_apache
    non_apache="$(printf '%s\n' "$listeners" | grep -viE "${APACHE_PROC}" || true)"

    if [[ -n "$non_apache" ]]; then
        error "El puerto TCP 80 ya está ocupado por otro proceso que no es Apache (${APACHE_PROC}):"
        echo "$non_apache" >&2
        if command -v fuser >/dev/null 2>&1; then
            local pids
            pids="$(fuser 80/tcp 2>/dev/null || true)"
            if [[ -n "$pids" ]]; then
                echo "Detalle del proceso:" >&2
                # shellcheck disable=SC2086
                ps -fp $pids >&2 || true
            fi
        fi
        error "Detén o reconfigura el servicio que ocupa el puerto 80 y vuelve a ejecutar este script."
        exit 1
    fi

    info "El puerto 80 ya está siendo utilizado por ${APACHE_PROC} (se reconfigurará de forma segura)."
}

install_packages() {
    if [[ "$OS_FAMILY" == "amzn" ]]; then
        info "Actualizando metadatos de repositorios (dnf makecache)..."
        dnf makecache --refresh -y

        local packages_to_install=()
        if ! rpm -q "$APACHE_PKG" >/dev/null 2>&1; then
            packages_to_install+=("$APACHE_PKG")
        else
            success "Apache (httpd) ya está instalado."
        fi

        if ! command -v ss >/dev/null 2>&1; then
            packages_to_install+=(iproute)
        fi

        if [[ ${#packages_to_install[@]} -gt 0 ]]; then
            info "Instalando paquetes necesarios: ${packages_to_install[*]}..."
            dnf install -y "${packages_to_install[@]}"
            success "Paquetes instalados correctamente."
        fi

        # En Amazon Linux 2023 suele venir curl-minimal; instalar curl solo si no existe el comando
        if ! command -v curl >/dev/null 2>&1; then
            info "Instalando curl..."
            dnf install -y --allowerasing curl
        fi
    else
        info "Actualizando repositorios de paquetes (apt-get update)..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y

        local packages_to_install=()
        if ! dpkg -s "$APACHE_PKG" >/dev/null 2>&1; then
            packages_to_install+=("$APACHE_PKG")
        else
            success "Apache2 ya está instalado."
        fi

        if ! command -v curl >/dev/null 2>&1; then
            packages_to_install+=(curl)
        fi

        if ! command -v ss >/dev/null 2>&1; then
            packages_to_install+=(iproute2)
        fi

        if [[ ${#packages_to_install[@]} -gt 0 ]]; then
            info "Instalando paquetes necesarios: ${packages_to_install[*]}..."
            apt-get install -y "${packages_to_install[@]}"
            success "Paquetes instalados correctamente."
        fi
    fi
}

escape_html() {
    local text="$1"
    text="${text//&/&amp;}"
    text="${text//</&lt;}"
    text="${text//>/&gt;}"
    text="${text//\"/&quot;}"
    printf '%s' "$text"
}

deploy_web_files() {
    local effective_name=""
    local should_customize=false

    if [[ -n "$CLI_SERVER_NAME" ]]; then
        effective_name="$CLI_SERVER_NAME"
        should_customize=true
    elif [[ -n "${SERVER_NAME:-}" ]]; then
        effective_name="$SERVER_NAME"
        should_customize=true
    elif [[ "$DEFAULT_SERVER_NAME" != "Servidor 1" ]]; then
        effective_name="$DEFAULT_SERVER_NAME"
        should_customize=true
    fi

    info "Copiando archivos web a ${WEB_ROOT}..."
    mkdir -p "$WEB_ROOT"
    cp "$SOURCE_HTML" "$TARGET_HTML"

    if [[ "$should_customize" == true ]]; then
        local safe_html_text
        safe_html_text="$(escape_html "$effective_name")"
        SAFE_TEXT="$safe_html_text" awk '
            function replace_tag(line, open_tag, close_tag, new_val,    start, end_pos, before, after) {
                start = index(line, open_tag)
                if (start == 0) return line
                end_pos = index(substr(line, start + length(open_tag)), close_tag)
                if (end_pos == 0) return line
                before = substr(line, 1, start + length(open_tag) - 1)
                after = substr(line, start + length(open_tag) + end_pos - 1)
                return before new_val after
            }
            {
                line = replace_tag($0, "<title>", "</title>", ENVIRON["SAFE_TEXT"])
                line = replace_tag(line, "<h1 id=\"server-name\">", "</h1>", ENVIRON["SAFE_TEXT"])
                print line
            }
        ' "$TARGET_HTML" > "${TARGET_HTML}.tmp"
        mv "${TARGET_HTML}.tmp" "$TARGET_HTML"
        info "Texto de la página configurado como: ${effective_name}"
    else
        info "Usando contenido de index.html (por defecto: Servidor 1)."
    fi

    chown root:root "$TARGET_HTML"
    chmod 0644 "$TARGET_HTML"

    if command -v restorecon >/dev/null 2>&1; then
        restorecon -F "$TARGET_HTML" >/dev/null 2>&1 || true
    fi

    success "Página web desplegada en ${TARGET_HTML}."
}

ensure_listen_0_0_0_0_80() {
    local conf_file="$1"

    if [[ ! -f "$conf_file" ]]; then
        printf "Listen 0.0.0.0:80\n" > "$conf_file"
        success "Creado ${conf_file} con Listen 0.0.0.0:80."
        return 0
    fi

    # Respaldo único si no existe aún
    if [[ ! -f "${conf_file}.orig" ]]; then
        cp "$conf_file" "${conf_file}.orig"
    fi

    local listen_count
    listen_count="$(grep -Ec '^[[:space:]]*Listen[[:space:]]+0\.0\.0\.0:80([[:space:]]|$)' "$conf_file" || true)"

    if [[ "$listen_count" -eq 1 ]] \
       && ! grep -Eq '^[[:space:]]*Listen[[:space:]]+(\*:|\[::\]:)?80([[:space:]]|$)' "$conf_file"; then
        success "La directiva Listen 0.0.0.0:80 ya está configurada en ${conf_file}."
        return 0
    fi

    awk '
        BEGIN { added = 0 }
        /^[[:space:]]*Listen[[:space:]]+(0\.0\.0\.0:|(\*:)|(\[::\]:))?80([[:space:]]|$)/ {
            if (!added) {
                print "Listen 0.0.0.0:80"
                added = 1
            }
            next
        }
        { print }
        END {
            if (!added) {
                print "Listen 0.0.0.0:80"
            }
        }
    ' "$conf_file" > "${conf_file}.tmp"

    mv "${conf_file}.tmp" "$conf_file"
    chmod 0644 "$conf_file"

    if command -v restorecon >/dev/null 2>&1; then
        restorecon -F "$conf_file" >/dev/null 2>&1 || true
    fi

    success "Configuración de escucha actualizada en ${conf_file} (Listen 0.0.0.0:80)."
}

configure_apache_amzn() {
    info "Configurando httpd (Amazon Linux 2023) para escuchar en 0.0.0.0:80..."
    ensure_listen_0_0_0_0_80 "$HTTPD_MAIN_CONF"

    info "Configurando VirtualHost HTTP en puerto 80 (${HTTPD_SITE_CONF})..."
    cat > "$HTTPD_SITE_CONF" <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot ${WEB_ROOT}
    DirectoryIndex index.html

    <Directory ${WEB_ROOT}>
        Options -Indexes +FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>

    ErrorLog logs/apache-webserver-error.log
    CustomLog logs/apache-webserver-access.log combined
</VirtualHost>
EOF
    chmod 0644 "$HTTPD_SITE_CONF"

    # Configurar ServerName global solo si no existe ninguno, para evitar aviso AH00558
    if ! grep -RqsE '^[[:space:]]*ServerName[[:space:]]+' "$HTTPD_MAIN_CONF" /etc/httpd/conf.d/*.conf 2>/dev/null; then
        printf "ServerName localhost:80\n" > "$HTTPD_SERVERNAME_CONF"
        chmod 0644 "$HTTPD_SERVERNAME_CONF"
    fi

    if command -v restorecon >/dev/null 2>&1; then
        restorecon -F /etc/httpd/conf.d/*.conf >/dev/null 2>&1 || true
    fi

    info "Validando sintaxis de configuración de httpd..."
    if ! httpd -t; then
        error "La validación de httpd (httpd -t) falló."
        exit 1
    fi
    success "Sitio httpd configurado y validado correctamente."
}

configure_apache_debian() {
    info "Configurando Apache2 (Debian/Ubuntu) para escuchar en 0.0.0.0:80..."
    ensure_listen_0_0_0_0_80 "$APACHE2_PORTS_CONF"

    info "Configurando VirtualHost HTTP en puerto 80 (${APACHE2_SITE_AVAIL})..."
    cat > "$APACHE2_SITE_AVAIL" <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot ${WEB_ROOT}

    <Directory ${WEB_ROOT}>
        Options -Indexes +FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/apache-webserver-error.log
    CustomLog \${APACHE_LOG_DIR}/apache-webserver-access.log combined
</VirtualHost>
EOF
    chmod 0644 "$APACHE2_SITE_AVAIL"

    # Configurar ServerName global solo si no existe ninguno, para evitar aviso AH00558
    if ! grep -RqsE '^[[:space:]]*ServerName[[:space:]]+' /etc/apache2/apache2.conf /etc/apache2/conf-enabled/ 2>/dev/null; then
        printf "ServerName localhost\n" > "$APACHE2_GLOBAL_CONF"
        chmod 0644 "$APACHE2_GLOBAL_CONF"
        a2enconf "${APACHE2_GLOBAL_CONF_NAME}" >/dev/null
    fi

    # Deshabilitar sitios por defecto (incluyendo SSL si existiera) sin tocar otras configs
    if [[ -L /etc/apache2/sites-enabled/000-default.conf ]]; then
        a2dissite 000-default.conf >/dev/null
    fi
    if [[ -L /etc/apache2/sites-enabled/default-ssl.conf ]]; then
        a2dissite default-ssl.conf >/dev/null
    fi

    a2ensite "${APACHE2_SITE_NAME}" >/dev/null

    info "Validando sintaxis de configuración de Apache2..."
    if ! apache2ctl configtest; then
        error "La validación de Apache2 (apache2ctl configtest) falló."
        exit 1
    fi
    success "Sitio Apache2 configurado y validado correctamente."
}

configure_apache() {
    if [[ "$OS_FAMILY" == "amzn" ]]; then
        configure_apache_amzn
    else
        configure_apache_debian
    fi
}

start_and_enable_apache() {
    check_port_80_conflict

    info "Habilitando arranque automático de ${APACHE_SERVICE}..."
    systemctl enable "$APACHE_SERVICE" >/dev/null

    info "Iniciando/reiniciando el servicio ${APACHE_SERVICE}..."
    if ! systemctl restart "$APACHE_SERVICE"; then
        error "No se pudo iniciar/reiniciar el servicio ${APACHE_SERVICE}."
        check_port_80_conflict || true
        systemctl status "$APACHE_SERVICE" --no-pager -l >&2 || true
        exit 1
    fi
}

get_machine_ips() {
    local ips=""
    if command -v hostname >/dev/null 2>&1; then
        ips="$(hostname -I 2>/dev/null | xargs || true)"
    fi
    if [[ -z "$ips" ]] && command -v ip >/dev/null 2>&1; then
        ips="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | xargs || true)"
    fi
    printf '%s' "$ips"
}

verify_installation() {
    info "Verificando estado del servicio ${APACHE_SERVICE}..."

    if ! systemctl is-enabled --quiet "$APACHE_SERVICE"; then
        error "${APACHE_SERVICE} no quedó habilitado para arrancar al inicio del sistema."
        exit 1
    fi

    if ! systemctl is-active --quiet "$APACHE_SERVICE"; then
        error "El servicio ${APACHE_SERVICE} no está activo."
        systemctl status "$APACHE_SERVICE" --no-pager -l >&2 || true
        exit 1
    fi

    local listeners
    listeners="$(get_port_80_listeners || true)"
    if [[ -z "$listeners" ]]; then
        error "${APACHE_SERVICE} está activo pero no se detecta ningún socket escuchando en el puerto 80."
        exit 1
    fi

    if ! printf '%s\n' "$listeners" | grep -Eq '0\.0\.0\.0:80'; then
        warn "Puerto 80 escuchando, pero verifica la interfaz detectada:"
        echo "$listeners"
    else
        success "Apache (${APACHE_SERVICE}) escuchando correctamente en 0.0.0.0:80."
    fi

    if command -v curl >/dev/null 2>&1; then
        local http_code
        http_code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1/ || true)"
        if [[ "$http_code" == "200" ]]; then
            success "Prueba HTTP local exitosa (HTTP 200)."
        else
            error "La prueba HTTP local devolvió código '${http_code:-sin respuesta}'."
            exit 1
        fi
    fi

    local ips
    ips="$(get_machine_ips)"
    echo ""
    success "Instalación completada correctamente."
    echo "------------------------------------------------------------"
    echo "  Servicio            : ${APACHE_SERVICE} (activo y habilitado al arranque)"
    echo "  Dirección de escucha: 0.0.0.0:80 (HTTP)"
    if [[ -n "$ips" ]]; then
        for ip_addr in $ips; do
            echo "  URL de acceso       : http://${ip_addr}"
        done
    else
        echo "  URL de acceso       : http://127.0.0.1"
    fi
    echo "  Verificación        : ./status.sh"
    echo "------------------------------------------------------------"
}

main() {
    parse_args "$@"
    check_os
    check_root
    check_source_files
    check_port_80_conflict
    install_packages
    deploy_web_files
    configure_apache
    start_and_enable_apache
    verify_installation
}

main "$@"
