#!/usr/bin/env bash
set -u

# ==============================================================================
# Apache-WebServer - Script de verificación de estado
# ==============================================================================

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

EXIT_CODE=0

section() {
    printf "\n${BLUE}=== %s ===${NC}\n" "$1"
}

if [[ "$(uname -s)" != "Linux" ]]; then
    printf "${RED}[ERROR]${NC} Este script debe ejecutarse en Linux.\n" >&2
    exit 1
fi

# 1. Estado del servicio Apache2
section "1. Estado del servicio Apache2"
if ! command -v systemctl >/dev/null 2>&1; then
    printf "${RED}[ERROR]${NC} No se encontró systemctl.\n"
    EXIT_CODE=1
else
    if systemctl is-active --quiet apache2; then
        printf "${GREEN}[OK]${NC} Servicio apache2: activo (running)\n"
    else
        printf "${RED}[FAIL]${NC} Servicio apache2: inactivo\n"
        EXIT_CODE=1
    fi

    if systemctl is-enabled --quiet apache2 2>/dev/null; then
        printf "${GREEN}[OK]${NC} Arranque automático: habilitado\n"
    else
        printf "${YELLOW}[AVISO]${NC} Arranque automático: deshabilitado o no configurado\n"
    fi

    systemctl status apache2 --no-pager -n 5 2>/dev/null || true
fi

# 2. Puerto en el que está escuchando
section "2. Puerto de escucha (TCP 80)"
PORT_80_OUT=""
if command -v ss >/dev/null 2>&1; then
    PORT_80_OUT="$(ss -tlnp 2>/dev/null | awk '$1 == "LISTEN" && $4 ~ /:80$/ {print}' || true)"
elif command -v netstat >/dev/null 2>&1; then
    PORT_80_OUT="$(netstat -tlnp 2>/dev/null | awk '$4 ~ /:80$/ && $6 == "LISTEN" {print}' || true)"
fi

if [[ -n "$PORT_80_OUT" ]]; then
    printf "${GREEN}[OK]${NC} Socket(s) escuchando en el puerto 80:\n"
    printf "%s\n" "$PORT_80_OUT"
else
    printf "${RED}[FAIL]${NC} No se detectó ningún servicio escuchando en el puerto TCP 80.\n"
    EXIT_CODE=1
fi

# 3. Direcciones IP disponibles de la máquina
section "3. Direcciones IP disponibles"
if command -v ip >/dev/null 2>&1; then
    ip -4 -brief addr show scope global 2>/dev/null || ip -4 -brief addr show 2>/dev/null || true
fi

ALL_IPS="$(hostname -I 2>/dev/null | xargs || true)"
if [[ -n "$ALL_IPS" ]]; then
    printf "Direcciones IP detectadas: %s\n" "$ALL_IPS"
    for ip_addr in $ALL_IPS; do
        printf "  -> http://%s\n" "$ip_addr"
    done
else
    printf "${YELLOW}[AVISO]${NC} No se detectaron direcciones IP externas. Prueba local: http://127.0.0.1\n"
fi

# 4. Prueba HTTP local mediante curl
section "4. Prueba HTTP local (curl)"
if ! command -v curl >/dev/null 2>&1; then
    printf "${RED}[ERROR]${NC} 'curl' no está instalado. Instálalo con: sudo apt-get install -y curl\n"
    EXIT_CODE=1
else
    HTTP_RESPONSE="$(curl -sS -w '\nHTTP_CODE:%{http_code}' --max-time 5 http://127.0.0.1/ 2>&1)"
    CURL_STATUS=$?

    if [[ $CURL_STATUS -ne 0 ]]; then
        printf "${RED}[FAIL]${NC} Error al conectar con http://127.0.0.1/: %s\n" "$HTTP_RESPONSE"
        EXIT_CODE=1
    else
        HTTP_CODE="$(printf '%s\n' "$HTTP_RESPONSE" | awk -F: '/^HTTP_CODE:/ {print $2}' | tail -n 1)"
        BODY="$(printf '%s\n' "$HTTP_RESPONSE" | sed '/^HTTP_CODE:/d')"
        VISIBLE_TEXT="$(printf '%s\n' "$BODY" | sed -n 's/.*<h1[^>]*>\(.*\)<\/h1>.*/\1/p' | head -n 1)"

        if [[ "$HTTP_CODE" == "200" ]]; then
            printf "${GREEN}[OK]${NC} Respuesta HTTP: %s\n" "$HTTP_CODE"
            if [[ -n "$VISIBLE_TEXT" ]]; then
                printf "Contenido mostrado: %s\n" "$VISIBLE_TEXT"
            fi
        else
            printf "${RED}[FAIL]${NC} Código HTTP inesperado: %s\n" "${HTTP_CODE:-desconocido}"
            EXIT_CODE=1
        fi
    fi
fi

echo ""
exit "$EXIT_CODE"
