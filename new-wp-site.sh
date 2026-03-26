#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════════════════
#  new-wp-site.sh — Crea e avvia un nuovo sito WordPress Docker
#  Repo template: https://github.com/PixellDevelopment/docker-wordpress
# ══════════════════════════════════════════════════════════════════════════════

set -euo pipefail

# ─── Colori ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# ─── Helpers ──────────────────────────────────────────────────────────────────
info()    { echo -e "${CYAN}▸ $*${RESET}"; }
success() { echo -e "${GREEN}✔ $*${RESET}"; }
warn()    { echo -e "${YELLOW}⚠ $*${RESET}"; }
error()   { echo -e "${RED}✖ $*${RESET}" >&2; }
header()  { echo -e "\n${BOLD}${CYAN}══ $* ══${RESET}\n"; }

ask() {
  # ask <varname> <prompt> [default]
  local varname="$1"
  local prompt="$2"
  local default="${3:-}"
  local display_default=""
  [[ -n "$default" ]] && display_default=" ${YELLOW}[${default}]${RESET}"
  echo -ne "${BOLD}${prompt}${RESET}${display_default}: "
  read -r input
  if [[ -z "$input" && -n "$default" ]]; then
    printf -v "$varname" '%s' "$default"
  else
    printf -v "$varname" '%s' "$input"
  fi
}

ask_secret() {
  local varname="$1"
  local prompt="$2"
  echo -ne "${BOLD}${prompt}${RESET} ${YELLOW}(nascosta)${RESET}: "
  read -rs input
  echo
  printf -v "$varname" '%s' "$input"
}

confirm() {
  # confirm <prompt> → ritorna 0 se y/Y/yes, 1 altrimenti
  echo -ne "${BOLD}$1${RESET} ${YELLOW}[y/N]${RESET}: "
  read -r answer
  [[ "$answer" =~ ^[Yy](es)?$ ]]
}

random_password() {
  # Genera una password sicura di 24 caratteri alfanumerici
  tr -dc 'A-Za-z0-9!@#$%^&*' </dev/urandom 2>/dev/null | head -c 24 || true
}

require_cmd() {
  for cmd in "$@"; do
    if ! command -v "$cmd" &>/dev/null; then
      error "Comando richiesto non trovato: $cmd"
      exit 1
    fi
  done
}

# ─── Banner ───────────────────────────────────────────────────────────────────
clear
echo -e "${BOLD}${CYAN}"
cat <<'EOF'
  ╔═══════════════════════════════════════════════╗
  ║   🐳 WordPress Docker — Setup Automatico      ║
  ║      by Pixell Development                    ║
  ╚═══════════════════════════════════════════════╝
EOF
echo -e "${RESET}"

# ─── Dipendenze ───────────────────────────────────────────────────────────────
require_cmd git docker

# Rileva se usare 'docker compose' (plugin v2) o 'docker-compose' (v1 standalone)
if docker compose version &>/dev/null 2>&1; then
  DOCKER_COMPOSE="docker compose"
  success "Rilevato Docker Compose v2 (plugin)."
elif command -v docker-compose &>/dev/null; then
  DOCKER_COMPOSE="docker-compose"
  warn "Docker Compose v2 non disponibile, uso docker-compose (v1 standalone)."
else
  error "Nessuna versione di Docker Compose trovata. Installa 'docker-compose-plugin' o 'docker-compose'."
  exit 1
fi

# ─── Configurazione del proxy nginx ───────────────────────────────────────────
# Percorso della cartella proxy (quella con docker-compose del proxy nginx)
# Puoi sovrascriverlo con la variabile d'ambiente PROXY_DATA_DIR prima di eseguire lo script
PROXY_DATA_DIR="${PROXY_DATA_DIR:-${HOME}/docker/proxy/data}"

header "1 · Informazioni generali del progetto"

ask PROJECT_NAME \
  "Nome del progetto (slug, solo lettere minuscole, numeri e trattini)" \
  "mysite"

# Sanitizza: lowercase, spazi → trattini
PROJECT_NAME="$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-')"

if [[ -d "$PROJECT_NAME" ]]; then
  error "La cartella '${PROJECT_NAME}' esiste già nella directory corrente."
  exit 1
fi

ask COMPOSE_PROJECT_NAME \
  "Nome del progetto Docker Compose (usato come prefisso container)" \
  "$PROJECT_NAME"

# ─── Domini ───────────────────────────────────────────────────────────────────
header "2 · Domini e SSL"

ask DOMAINS \
  "Dominio principale del sito (es. mysite.example.com)" \
  ""
while [[ -z "$DOMAINS" ]]; do
  warn "Il dominio non può essere vuoto."
  ask DOMAINS "Dominio principale del sito" ""
done

ask VITE_PUBLIC_HOST \
  "Sottodominio Vite per HMR (es. vite.mysite.example.com)" \
  "vite.${DOMAINS}"

ask LETSENCRYPT_EMAIL \
  "Email per i certificati Let's Encrypt" \
  ""
while [[ -z "$LETSENCRYPT_EMAIL" ]]; do
  warn "L'email non può essere vuota."
  ask LETSENCRYPT_EMAIL "Email Let's Encrypt" ""
done

# ─── Database ─────────────────────────────────────────────────────────────────
header "3 · Database"

ask CONTAINER_DB_NAME \
  "Nome/host del container database (solitamente condiviso tra siti)" \
  "mariadb"

ask MYSQL_DATABASE \
  "Nome del database MySQL" \
  "${PROJECT_NAME//-/_}_db"

ask MYSQL_USER \
  "Utente MySQL" \
  "${PROJECT_NAME//-/_}_user"

DEFAULT_PASS="$(random_password)"
echo -ne "${BOLD}Password MySQL${RESET} ${YELLOW}[Invio per generarne una sicura]${RESET}: "
read -rs MYSQL_PASSWORD
echo
if [[ -z "$MYSQL_PASSWORD" ]]; then
  MYSQL_PASSWORD="$DEFAULT_PASS"
  success "Password generata automaticamente."
fi

DEFAULT_ROOT_PASS="$(random_password)"
echo -ne "${BOLD}Password root MySQL${RESET} ${YELLOW}[Invio per generarne una sicura]${RESET}: "
read -rs MYSQL_ROOT_PASSWORD
echo
if [[ -z "$MYSQL_ROOT_PASSWORD" ]]; then
  MYSQL_ROOT_PASSWORD="$DEFAULT_ROOT_PASS"
  success "Password root generata automaticamente."
fi

# ─── WordPress ────────────────────────────────────────────────────────────────
header "4 · WordPress"

ask SITE_IMAGE   "Immagine WordPress" "wordpress"
ask SITE_VERSION "Versione immagine"  "latest"

ask WORDPRESS_TABLE_PREFIX \
  "Prefisso tabelle WordPress" \
  "wp_"

CONTAINER_SITE_NAME="${PROJECT_NAME}-wordpress"
ask CONTAINER_SITE_NAME \
  "Nome container WordPress" \
  "$CONTAINER_SITE_NAME"

ask SITE_FILES \
  "Path dove salvare i file WordPress sull'host" \
  "./data/site"

ask APACHE_USER_ID \
  "UID utente host Apache (verifica con: id -u)" \
  "$(id -u)"

ask LOGGING_OPTIONS_MAX_SIZE \
  "Max dimensione log container" \
  "200k"

# ─── Tema Vite ────────────────────────────────────────────────────────────────
header "5 · Tema Vite / HMR"

ENABLE_VITE=true
if confirm "Vuoi abilitare il container Vite (hot reload per sviluppo)?"; then
  ask THEME_NAME \
    "Nome cartella del tema WordPress (dentro wp-content/themes/)" \
    "my-theme"
else
  ENABLE_VITE=false
  THEME_NAME="my-theme"
  info "Container Vite non verrà incluso nel docker-compose."
fi

# ─── Percorso proxy ───────────────────────────────────────────────────────────
header "6 · Configurazione proxy nginx"

ask PROXY_DATA_DIR \
  "Percorso cartella data del proxy nginx-proxy" \
  "$PROXY_DATA_DIR"

# Nome del container nginx-proxy (legge il default dal .env del proxy se presente)
_DEFAULT_NGINX_CONTAINER="proxy-web"
_PROXY_ENV_FILE="$(dirname "$PROXY_DATA_DIR")/.env"
if [[ -f "$_PROXY_ENV_FILE" ]]; then
  _parsed="$(grep -E '^NGINX_WEB_SEVICE_NAME=' "$_PROXY_ENV_FILE" | cut -d= -f2 | tr -d '"' | tr -d "'")"
  [[ -n "$_parsed" ]] && _DEFAULT_NGINX_CONTAINER="$_parsed"
fi

ask NGINX_PROXY_CONTAINER \
  "Nome del container nginx-proxy (NGINX_WEB_SEVICE_NAME nel .env del proxy)" \
  "$_DEFAULT_NGINX_CONTAINER"

VHOST_DIR="${PROXY_DATA_DIR}/vhost.d"

# ══════════════════════════════════════════════════════════════════════════════
#  Riepilogo
# ══════════════════════════════════════════════════════════════════════════════
header "Riepilogo configurazione"

echo -e "  ${BOLD}Progetto:${RESET}        $PROJECT_NAME"
echo -e "  ${BOLD}Dominio:${RESET}         $DOMAINS"
echo -e "  ${BOLD}Vite host:${RESET}       $VITE_PUBLIC_HOST"
echo -e "  ${BOLD}Email SSL:${RESET}       $LETSENCRYPT_EMAIL"
echo -e "  ${BOLD}DB host:${RESET}         $CONTAINER_DB_NAME"
echo -e "  ${BOLD}DB name:${RESET}         $MYSQL_DATABASE"
echo -e "  ${BOLD}DB user:${RESET}         $MYSQL_USER"
echo -e "  ${BOLD}WP container:${RESET}    $CONTAINER_SITE_NAME"
echo -e "  ${BOLD}WP files:${RESET}        $SITE_FILES"
echo -e "  ${BOLD}Vite abilitato:${RESET}  $ENABLE_VITE"
[[ "$ENABLE_VITE" == "true" ]] && echo -e "  ${BOLD}Tema:${RESET}            $THEME_NAME"
echo -e "  ${BOLD}vhost.d path:${RESET}    $VHOST_DIR"
echo -e "  ${BOLD}nginx container:${RESET} $NGINX_PROXY_CONTAINER"
echo

if ! confirm "Tutto corretto? Procedere con la creazione?"; then
  warn "Operazione annullata."
  exit 0
fi

# ══════════════════════════════════════════════════════════════════════════════
#  Creazione progetto
# ══════════════════════════════════════════════════════════════════════════════

# ─── Funzione reload proxy ────────────────────────────────────────────────────
reload_nginx_proxy() {
  local container="$1"
  if docker inspect "$container" &>/dev/null; then
    local state
    state="$(docker inspect --format '{{.State.Status}}' "$container" 2>/dev/null)"
    if [[ "$state" == "running" ]]; then
      info "Invio SIGHUP al container nginx '${container}' per ricaricare la configurazione..."
      if docker kill --signal=HUP "$container" &>/dev/null; then
        success "nginx-proxy ricaricato (SIGHUP inviato a '${container}')."
      else
        warn "SIGHUP fallito su '${container}'. Ricarica manualmente con:"
        echo -e "  ${BOLD}docker kill --signal=HUP ${container}${RESET}"
      fi
    else
      warn "Container '${container}' trovato ma non in stato 'running' (stato: ${state})."
      warn "Avvia il proxy prima di procedere, oppure ricarica manualmente dopo."
    fi
  else
    warn "Container '${container}' non trovato su questo host."
    warn "Se il proxy è in esecuzione, ricarica manualmente con:"
    echo -e "  ${BOLD}docker kill --signal=HUP ${container}${RESET}"
  fi
}

header "Creazione progetto"

# 1. Clone del template
info "Clono il template da GitHub..."
git clone --depth=1 \
  https://github.com/PixellDevelopment/docker-wordpress \
  "$PROJECT_NAME"
success "Repository clonato in ./${PROJECT_NAME}"

# Rimuovi la storia git del template
rm -rf "${PROJECT_NAME}/.git"
cd "$PROJECT_NAME"

# 2. Scrittura del file .env
info "Genero il file .env..."

cat > .env <<ENV
# ──────────────────────────────────────────────────────────────
# .env — generato automaticamente da new-wp-site.sh
# Progetto: ${PROJECT_NAME}
# Data:     $(date '+%Y-%m-%d %H:%M:%S')
# ──────────────────────────────────────────────────────────────

COMPOSE_PROJECT_NAME=${COMPOSE_PROJECT_NAME}

# ─── Rete ─────────────────────────────────────────────────────
NETWORK=proxy

# ─── Database ─────────────────────────────────────────────────
DB_IMAGE=mysql
DB_VERSION=latest

CONTAINER_DB_NAME=${CONTAINER_DB_NAME}
DB_FILES=./data/db

MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}
MYSQL_DATABASE=${MYSQL_DATABASE}
MYSQL_USER=${MYSQL_USER}
MYSQL_PASSWORD=${MYSQL_PASSWORD}

# ─── WordPress ────────────────────────────────────────────────
SITE_IMAGE=${SITE_IMAGE}
SITE_VERSION=${SITE_VERSION}

SITE_FILES=${SITE_FILES}
CONTAINER_SITE_NAME=${CONTAINER_SITE_NAME}

LOGGING_OPTIONS_MAX_SIZE=${LOGGING_OPTIONS_MAX_SIZE}
WORDPRESS_TABLE_PREFIX=${WORDPRESS_TABLE_PREFIX}

# ─── Domini ───────────────────────────────────────────────────
DOMAINS=${DOMAINS}
VITE_PUBLIC_HOST=${VITE_PUBLIC_HOST}

# ─── Tema Vite ────────────────────────────────────────────────
THEME_NAME=${THEME_NAME}

# ─── Let's Encrypt ────────────────────────────────────────────
LETSENCRYPT_EMAIL=${LETSENCRYPT_EMAIL}

# ─── Apache ───────────────────────────────────────────────────
APACHE_USER_ID=#${APACHE_USER_ID}

# ─── Nomi interni docker-compose ──────────────────────────────
REPLACE_DB_SERVICE_NAME=${PROJECT_NAME}-db
REPLACE_SITE_SERVICE_NAME=${CONTAINER_SITE_NAME}
ENV

success "File .env creato."

# 3. Se Vite è disabilitato, commenta il servizio nel docker-compose.yml
if [[ "$ENABLE_VITE" == "false" ]]; then
  info "Disabilito il servizio Vite nel docker-compose.yml..."
  if [[ -f "docker-compose.yml" ]]; then
    # Commenta le righe del servizio vite (dalla riga "  vite:" in poi fino al prossimo servizio o network)
    python3 - <<'PYEOF'
import re, sys

with open("docker-compose.yml", "r") as f:
    content = f.read()

# Commenta il blocco del servizio vite
content = re.sub(
    r'(\n  # ─── Vite.*?(?=\n  [a-zA-Z]|\nnetworks:))',
    lambda m: '\n'.join('  # ' + line if not line.startswith('  #') else line
                        for line in m.group(0).split('\n')),
    content,
    flags=re.DOTALL
)

with open("docker-compose.yml", "w") as f:
    f.write(content)
PYEOF
    success "Servizio Vite commentato."
  else
    warn "docker-compose.yml non trovato, impossibile commentare Vite."
  fi
fi

# 4. Creazione cartella data/site
info "Creo la struttura delle cartelle..."
mkdir -p data/site data/db
success "Cartelle create: data/site, data/db"

# 5. File vhost.d nel proxy nginx
info "Configuro il vhost nel proxy nginx..."

if [[ -d "$VHOST_DIR" ]]; then
  VHOST_FILE="${VHOST_DIR}/${DOMAINS}"
  cat > "$VHOST_FILE" <<VHOST
proxy_http_version 1.1;
proxy_set_header Upgrade \$http_upgrade;
proxy_set_header Connection "upgrade";
proxy_read_timeout 86400;
VHOST
  success "File vhost creato: ${VHOST_FILE}"

  # Se Vite è abilitato, crea anche il vhost per il sottodominio Vite
  if [[ "$ENABLE_VITE" == "true" ]]; then
    VHOST_VITE_FILE="${VHOST_DIR}/${VITE_PUBLIC_HOST}"
    cat > "$VHOST_VITE_FILE" <<VHOSTVITE
proxy_http_version 1.1;
proxy_set_header Upgrade \$http_upgrade;
proxy_set_header Connection "upgrade";
proxy_read_timeout 86400;
VHOSTVITE
    success "File vhost Vite creato: ${VHOST_VITE_FILE}"
  fi

  # Ricarica nginx-proxy per applicare subito i nuovi vhost
  reload_nginx_proxy "$NGINX_PROXY_CONTAINER"
else
  warn "La cartella ${VHOST_DIR} non esiste."
  warn "Creo i file vhost localmente in ./vhost.d/ — spostali manualmente."
  mkdir -p ./vhost.d
  cat > "./vhost.d/${DOMAINS}" <<VHOST
proxy_http_version 1.1;
proxy_set_header Upgrade \$http_upgrade;
proxy_set_header Connection "upgrade";
proxy_read_timeout 86400;
VHOST
  if [[ "$ENABLE_VITE" == "true" ]]; then
    cat > "./vhost.d/${VITE_PUBLIC_HOST}" <<VHOSTVITE
proxy_http_version 1.1;
proxy_set_header Upgrade \$http_upgrade;
proxy_set_header Connection "upgrade";
proxy_read_timeout 86400;
VHOSTVITE
  fi
  warn "File vhost salvati in ./vhost.d/ — dopo aver copiato in ${VHOST_DIR} esegui:"
  echo -e "  ${BOLD}docker kill --signal=HUP ${NGINX_PROXY_CONTAINER}${RESET}"
fi

# 6. Avvio del progetto
header "Avvio del progetto"

_THEMES_DIR_ABS=""
# Risolvi il path assoluto della cartella themes (SITE_FILES può essere relativo)
if [[ "$SITE_FILES" = /* ]]; then
  _THEMES_DIR_ABS="${SITE_FILES}/wp-content/themes"
else
  _THEMES_DIR_ABS="$(pwd)/${SITE_FILES#./}/wp-content/themes"
fi

_do_start=false
if confirm "Vuoi avviare i container adesso con '${DOCKER_COMPOSE} up -d'?"; then
  _do_start=true
  info "Avvio i container..."
  $DOCKER_COMPOSE up -d
  success "Container avviati!"
  echo
  info "Stato dei container:"
  $DOCKER_COMPOSE ps
else
  info "Per avviare manualmente, entra nella cartella e lancia:"
  echo -e "  ${BOLD}cd ${PROJECT_NAME} && ${DOCKER_COMPOSE} up -d${RESET}"
fi

# 7. Setup tema starter (solo se i container sono stati avviati)
if [[ "$_do_start" == "true" ]]; then
  header "7 · Setup tema starter"

  # Attendi che WordPress abbia inizializzato wp-content/themes
  info "Attendo che WordPress inizializzi wp-content/themes..."
  _wait=0
  _max_wait=120
  until [[ -d "$_THEMES_DIR_ABS" ]]; do
    if (( _wait >= _max_wait )); then
      warn "Timeout: la cartella themes non è ancora apparsa dopo ${_max_wait}s."
      warn "Puoi eseguire manualmente il setup del tema dopo con:"
      echo -e "  ${BOLD}bash $(pwd)/setup-theme.sh${RESET}"
      break
    fi
    sleep 3
    (( _wait += 3 ))
    echo -ne "\r  ${CYAN}▸ In attesa... ${_wait}s / ${_max_wait}s${RESET}   "
  done
  echo

  if [[ -d "$_THEMES_DIR_ABS" ]]; then
    success "Cartella themes trovata: ${_THEMES_DIR_ABS}"

    # Clone del tema starter
    info "Clono il tema starter (pixell-starter)..."
    if git clone --depth=1 \
        https://github.com/PixellDevelopment/pixell-starter.git \
        "${_THEMES_DIR_ABS}/pixell-starter" 2>&1; then
      # Rinomina la cartella con il nome tema scelto (se diverso dal default)
      if [[ "$THEME_NAME" != "pixell-starter" && -n "$THEME_NAME" ]]; then
        mv "${_THEMES_DIR_ABS}/pixell-starter" "${_THEMES_DIR_ABS}/${THEME_NAME}"
        success "Tema clonato e rinominato in: ${THEME_NAME}"
      else
        success "Tema clonato in: pixell-starter"
      fi
      # Rimuovi la history git del tema (opzionale, mantiene pulito)
      rm -rf "${_THEMES_DIR_ABS}/${THEME_NAME:-pixell-starter}/.git"
    else
      warn "Clone del tema starter fallito. Controlla la connessione a GitHub."
    fi

    # Rimozione temi Twenty* di default
    info "Rimuovo i temi WordPress predefiniti (twenty*)..."
    _removed=0
    for _theme_dir in "${_THEMES_DIR_ABS}"/twenty*; do
      if [[ -d "$_theme_dir" ]]; then
        rm -rf "$_theme_dir"
        success "Rimosso: $(basename "$_theme_dir")"
        (( _removed++ )) || true
      fi
    done
    if (( _removed == 0 )); then
      info "Nessun tema twenty* trovato (potrebbero non essere stati ancora scaricati da WordPress)."
    fi
  fi
fi

# ──────────────────────────────────────────────────────────────────────────────
header "✅ Setup completato"

echo -e "  ${BOLD}Sito:${RESET}     https://${DOMAINS}"
[[ "$ENABLE_VITE" == "true" ]] && \
  echo -e "  ${BOLD}Vite:${RESET}     https://${VITE_PUBLIC_HOST}"
echo -e "  ${BOLD}Cartella:${RESET}  $(pwd)"
echo -e "  ${BOLD}Tema:${RESET}      ${THEME_NAME:-pixell-starter}"
echo
warn "Ricorda: i DNS dei domini devono puntare a questo server per il certificato SSL."
echo
