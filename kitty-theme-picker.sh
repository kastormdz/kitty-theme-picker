#!/usr/bin/env bash

THEMES_DIR="${HOME}/.config/kitty/themes"
STORED="${HOME}/.config/kitty/current-theme.conf"
TOTAL_MIN_THEMES=400
DEXPOTA_URL="https://github.com/dexpota/kitty-themes/archive/refs/heads/master.tar.gz"
KITTY_THEMES_URL="https://github.com/kovidgoyal/kitty-themes/archive/refs/heads/master.tar.gz"
SELF_URL="https://raw.githubusercontent.com/kastormdz/kitty-theme-picker/main/kitty-theme-picker.sh"

die() { printf 'error: %s\n' "$1" >&2; exit 1; }

# El directorio temporal se crea solo cuando hace falta: --apply y --preview
# corren en cada movimiento del cursor y no usan TMP, asi que no pagan el
# mktemp ni el rm.
TMP=""
ensure_tmp() {
  [[ -n "$TMP" ]] && return 0
  TMP="$(mktemp -d 2>/dev/null)"
  [[ -n "$TMP" ]] || die "no pude crear TMP"
  trap '[[ -n "${TMP:-}" ]] && rm -rf "$TMP"' EXIT
}

COLOR_KEYS='foreground|background|selection_foreground|selection_background|cursor|cursor_text_color|cursor_trail_color|url_color|visual_bell_color|active_border_color|inactive_border_color|bell_border_color|window_title_bar_active_foreground|window_title_bar_active_background|window_title_bar_inactive_foreground|window_title_bar_inactive_background|active_tab_foreground|active_tab_background|inactive_tab_foreground|inactive_tab_background|tab_bar_background|tab_bar_margin_color|scrollbar_handle_color|scrollbar_track_color|mark[123]_(foreground|background)|wayland_titlebar_color|macos_titlebar_color|color(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
KEY_RE="^[[:space:]]*(${COLOR_KEYS})[[:space:]]"

# Socket de control remoto de kitty. Se busca primero en el runtime dir del
# usuario (0700 y per-user: no depende del umask ni de un /tmp compartido) y
# despues en /tmp, que es donde vivia la config vieja.
SOCK_NAME='kitty-theme-sync'
if [[ -n "${KITTY_PICKER_SOCK_DIR:-}" ]]; then
  SOCK_BASES=("$KITTY_PICKER_SOCK_DIR")
else
  SOCK_BASES=()
  [[ -n "${XDG_RUNTIME_DIR:-}" ]] && SOCK_BASES+=("$XDG_RUNTIME_DIR")
  SOCK_BASES+=('/tmp')
fi

usage() {
  cat <<'USO'
kitty-theme-picker - selector interactivo de temas para kitty con preview en vivo

uso:
  kitty-theme-picker.sh             abre el selector (Enter aplica y guarda, Esc restaura)
  kitty-theme-picker.sh install     instala en ~/.local/bin, completa temas y valida el entorno
  kitty-theme-picker.sh refresh     re-descarga las colecciones para sumar temas nuevos
  kitty-theme-picker.sh -h          muestra esta ayuda

  instalar directamente desde GitHub (una sola linea):
    curl -fsSL https://raw.githubusercontent.com/kastormdz/kitty-theme-picker/main/kitty-theme-picker.sh | bash
USO
}

check_deps() {
  local c
  for c in fzf kitty awk sort cksum; do
    command -v "$c" >/dev/null 2>&1 || die "dependencia faltante: $c"
  done
  (( BASH_VERSINFO[0] >= 4 )) || die "requiere bash >= 4 (esta corriendo ${BASH_VERSION})"
}

fzf_has_pos() {
  local v maj rest min
  v="$(fzf --version 2>/dev/null)" || return 1
  maj="${v%%.*}"
  rest="${v#*.}"
  min="${rest%%.*}"
  (( maj > 0 || min >= 28 )) 2>/dev/null
}

find_sockets() {
  local seen="|" s d i j t
  local socks=()
  # seen es local de find_sockets: add_sock lo ve por scoping dinamico de bash
  add_sock() {
    [[ -n "$1" && -S "$1" && "$seen" != *"|$1|"* ]] || return 0
    printf '%s\n' "$1"
    seen+="|$1|"
  }
  # lo que el entorno ya nos dice: el socket elegido por el picker y el de la
  # ventana donde corremos (kitty exporta KITTY_LISTEN_ON a sus hijos)
  for s in "${KITTY_PICKER_SOCK:-}" "${KITTY_LISTEN_ON:-}"; do add_sock "${s#unix:}"; done
  # el nombre fijo en cada base conocida, en orden de preferencia
  for d in "${SOCK_BASES[@]}"; do add_sock "$d/$SOCK_NAME"; done
  # instancias con el pid sufijado, la mas nueva primero. Glob de bash y orden
  # por mtime en bash puro: dos ls -t por movimiento de cursor eran dos forks.
  for d in "${SOCK_BASES[@]}"; do
    socks=()
    for s in "$d/$SOCK_NAME"-*; do
      [[ -S "$s" ]] && socks+=("$s")
    done
    for ((i = 1; i < ${#socks[@]}; i++)); do
      for ((j = i; j > 0; j--)); do
        [[ "${socks[j]}" -nt "${socks[j-1]}" ]] || break
        t="${socks[j]}"; socks[j]="${socks[j-1]}"; socks[j-1]="$t"
      done
    done
    for s in "${socks[@]}"; do add_sock "$s"; done
  done
  [[ "$seen" != "|" ]]
}

find_socket() {
  local s
  IFS= read -r s < <(find_sockets) || return 1
  [[ -n "$s" ]] || return 1
  printf '%s\n' "$s"
}

kc() {
  local sock="${KITTY_PICKER_SOCK:-}"
  sock="${sock#unix:}"
  if [[ -z "$sock" || ! -S "$sock" ]]; then
    sock="$(find_socket)" || return 1
  fi
  kitty @ --to "unix:${sock}" "$@"
}

resolve_theme() {
  local _n="$1" _var="${2:-}" _f
  case "$_n" in
    /*) _f="$_n" ;;
    *)  _f="${THEMES_DIR}/${_n}.conf" ;;
  esac
  if [[ -n "$_var" ]]; then
    printf -v "$_var" '%s' "$_f"
  else
    printf '%s\n' "$_f"
  fi
}

load_theme_pairs() {
  local line k v
  THEME_PAIRS=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ $KEY_RE ]] || continue
    k="${line%%[[:space:]]*}"
    v="${line#"$k"}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%%[[:space:]]*}"
    [[ -n "$v" ]] || continue
    THEME_PAIRS+=("$k=$v")
  done < "${1:-/dev/stdin}"
  ((${#THEME_PAIRS[@]}))
}

take_snapshot() {
  ensure_tmp
  local s out
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    out="$(KITTY_PICKER_SOCK="$s" kc get-colors 2>/dev/null | awk '$0 ~ re' re="$KEY_RE")"
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" > "$TMP/orig.txt"
      export KITTY_PICKER_SOCK="$s"
      return 0
    fi
  done < <(find_sockets)
  return 1
}

restore_original() {
  [[ -s "$TMP/orig.txt" ]] || return 0
  load_theme_pairs "$TMP/orig.txt" || return 0
  kc set-colors -a "${THEME_PAIRS[@]}" 2>/dev/null
}

unmark() {
  local _s="$1" _pre _resto _sec _var="${2:-}"
  while [[ "$_s" == *$'\e'[* ]]; do
    _pre="${_s%%$'\e'[*}"
    _resto="${_s#*$'\e'[}"
    _sec="${_resto%%m*}"
    [[ "$_sec" == "$_resto" ]] && break
    _s="${_pre}${_resto#"$_sec"m}"
  done
  case "$_s" in
    '★ '*) _s="${_s#★ }" ;;
    '  '*) _s="${_s#  }" ;;
  esac
  if [[ -n "$_var" ]]; then
    printf -v "$_var" '%s' "$_s"
  else
    printf '%s\n' "$_s"
  fi
}

apply_theme_file() {
  local f="$1"
  load_theme_pairs "$f" || return 1
  kc set-colors -a "${THEME_PAIRS[@]}" 2>/dev/null
}

do_apply() {
  local n f
  unmark "$1" n
  resolve_theme "$n" f
  [[ -f "$f" ]] || return 1
  apply_theme_file "$f"
}

# Aplica sobre los colores "configured" de kitty, que son los que heredan las
# ventanas nuevas. Se usa solo al confirmar: durante el preview no se toca para
# que cancelar no requiera restaurar un estado que no se puede leer de vuelta.
apply_configured() {
  [[ -s "$STORED" ]] || return 0
  load_theme_pairs "$STORED" || return 0
  kc set-colors -a --configured "${THEME_PAIRS[@]}" 2>/dev/null && return 0
  kc set-colors -a "${THEME_PAIRS[@]}" 2>/dev/null
}

do_preview() {
  local n f
  unmark "$1" n
  resolve_theme "$n" f
  [[ -f "$f" ]] || return 0
  # fzf ejecuta el preview de forma asincrona y mata el grupo de procesos al
  # cambiar de foco. Aplicar aca evita el execute-silent sincrono del bind
  # focus, que bloqueaba la UI mientras kitty @ respondia.
  apply_theme_file "$f" || true
  local name="${f##*/}"
  name="${name%.conf}"
  local host_tag="${KITTY_PICKER_HOST:-${USER:-$(id -un)}@$(hostname -s 2>/dev/null || echo localhost)}"
  local ver="${KITTY_PICKER_VER:-$(kitty --version 2>/dev/null)}"
  ver="${ver% created*}"

  local bg="" fg="" pair
  for pair in "${THEME_PAIRS[@]}"; do
    case "$pair" in
      background=*) bg="${pair#background=}" ;;
      foreground=*) fg="${pair#foreground=}" ;;
    esac
  done

  echo
  printf '  \033[1m%s\033[0m\n' "$name"
  [ -n "$bg" ] && printf '  \033[2mfondo %-9s texto %s\033[0m\n' "$bg" "$fg"
  echo
  printf '  '
  local c
  for c in 41 42 44 46 43 45 47 40; do printf '\033[%sm  \033[0m' "$c"; done
  echo
  printf '  '
  for c in 101 102 104 106 103 105 107 100; do printf '\033[%sm  \033[0m' "$c"; done
  echo
  echo
  printf '  \033[32m%s\033[0m \033[34m~\033[0m $ kitty --version\n' "$host_tag"
  printf '  %s\n' "${ver:-kitty}"
  printf '  \033[32m%s\033[0m \033[34m~\033[0m $ git diff\n' "$host_tag"
  printf '  \033[32m+ linea agregada\033[0m\n'
  printf '  \033[31m- linea eliminada\033[0m\n'
  printf '  \033[33mwarning: algo requiere atencion\033[0m\n'
  printf '  \033[90m# comentario apagado\033[0m\n'
  printf '  \033[36mcyan\033[0m  \033[35mmagenta\033[0m  \033[94mbright-cyan\033[0m  \033[91mbright-red\033[0m\n'
  echo
}

warn() { printf 'aviso: %s\n' "$1" >&2; }

theme_count() {
  local f n=0
  for f in "$THEMES_DIR"/*.conf; do
    [[ -e "$f" ]] && n=$((n+1))
  done
  printf '%s\n' "$n"
}

fetch_collection() {
  ensure_tmp
  local url="$1" label="$2" t="$TMP/coll.$$"
  command -v tar >/dev/null 2>&1 || { warn "sin tar, no puedo bajar $label"; return 1; }
  local -a dl
  if command -v curl >/dev/null 2>&1; then
    dl=(curl -fsSL "$url" -o "$t/c.tgz")
  elif command -v wget >/dev/null 2>&1; then
    dl=(wget -qO "$t/c.tgz" "$url")
  else
    warn "sin curl ni wget, no puedo bajar $label"
    return 1
  fi
  mkdir -p "$t"
  printf 'bajando coleccion %s...\n' "$label" >&2
  "${dl[@]}" || { warn "fallo la descarga de $label"; rm -rf "$t"; return 1; }
  tar --no-same-owner --no-same-permissions -xzf "$t/c.tgz" -C "$t" 2>/dev/null \
    || { warn "no pude extraer $label"; rm -rf "$t"; return 1; }
  local -a files=()
  local f
  while IFS= read -r -d '' f; do
    files+=("$f")
  done < <(find "$t" -type f -path '*/themes/*.conf' -print0 2>/dev/null)
  if ((${#files[@]})); then
    cp -n -- "${files[@]}" "$THEMES_DIR/" 2>/dev/null || true
  fi
  rm -rf "$t"
}

ensure_themes() {
  mkdir -p "$THEMES_DIR"
  local have failed=0
  have="$(theme_count)"
  (( have >= TOTAL_MIN_THEMES )) && return 0
  warn "hay $have temas (umbral $TOTAL_MIN_THEMES) — completando coleccion"
  fetch_collection "$DEXPOTA_URL" "dexpota/kitty-themes" || failed=1
  fetch_collection "$KITTY_THEMES_URL" "kovidgoyal/kitty-themes (oficial)" || failed=1
  printf '%s temas disponibles\n' "$(theme_count)" >&2
  (( failed == 0 )) || warn "no pude descargar todas las colecciones"
}

build_list() {
  local f n
  for f in "$THEMES_DIR"/*.conf; do
    [[ -e "$f" ]] || return 0
    n="${f##*/}"
    printf '%s\n' "${n%.conf}"
  done | LC_ALL=C sort -f > "$1"
}

mark_display() {
  local src="$1" dst="$2" cur="$3" line
  if [[ -n "$cur" ]]; then
    while IFS= read -r line; do
      if [[ "$line" == "$cur" ]]; then
        printf '\033[1;33m★ \033[0m\033[1m%s\033[0m\n' "$line"
      else
        printf '  %s\n' "$line"
      fi
    done < "$src" > "$dst"
  else
    while IFS= read -r line; do printf '  %s\n' "$line"; done < "$src" > "$dst"
  fi
}

detect_active() {
  [[ -f "$STORED" ]] || return 0
  local crc sz hit
  read -r crc sz _ < <(cksum "$STORED" 2>/dev/null) || return 0
  hit="$(cksum "$THEMES_DIR"/*.conf 2>/dev/null | awk -v c="$crc" -v s="$sz" '$1==c && $2==s { sub(/^[^ \t]+[ \t]+[^ \t]+[ \t]+/, ""); print; exit }')" || return 0
  [[ -n "$hit" ]] || return 0
  local n="${hit##*/}"
  printf '%s\n' "${n%.conf}"
}

do_install() {
  local self src bin_dir dst dl_tmp
  src="${BASH_SOURCE[0]:-}"
  bin_dir="${HOME}/.local/bin"
  dst="${bin_dir}/kitty-theme-picker.sh"

  if [[ -n "$src" && -f "$src" ]]; then
    self="$(readlink -f -- "$src" 2>/dev/null || realpath -- "$src" 2>/dev/null || printf '%s\n' "$src")"
    [[ -r "$self" ]] || die "no puedo leer el script fuente ($self)"
  else
    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 \
      || die "necesito curl o wget para descargarme"
    dl_tmp="$(mktemp)" || die "no pude crear archivo temporal"
    trap 'rm -f "${dl_tmp:-}"' EXIT
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL "$SELF_URL" -o "$dl_tmp" \
        || die "fallo al descargar desde $SELF_URL"
    else
      wget -qO "$dl_tmp" "$SELF_URL" \
        || die "fallo al descargar desde $SELF_URL"
    fi
    [[ -s "$dl_tmp" ]] || die "descarga vacia desde $SELF_URL"
    chmod 755 "$dl_tmp"
    self="$dl_tmp"
    printf 'descargado desde %s\n' "$SELF_URL"
  fi

  mkdir -p "$bin_dir"

  if [[ -L "$dst" ]]; then
    printf 'script: ya instalado por enlace simbolico (%s -> %s)\n' "$dst" "$(readlink -- "$dst")"
  elif [[ "$self" == "$dst" ]]; then
    printf 'script: ya vive en %s\n' "$dst"
  elif [[ -f "$dst" ]] && cmp -s -- "$self" "$dst" 2>/dev/null; then
    [[ -x "$dst" ]] || chmod 755 "$dst" || die "no pude hacer ejecutable $dst"
    printf 'script: ya esta al dia en %s\n' "$dst"
  else
    [[ -d "$dst" ]] && die "$dst es un directorio"
    cp -f -- "$self" "$dst" || die "no pude copiar el script a $dst"
    chmod 755 "$dst" || die "no pude hacer ejecutable $dst"
    printf 'script: copiado a %s\n' "$dst"
  fi

  if [[ -n "${dl_tmp:-}" ]]; then
    rm -f "$dl_tmp"
    trap - EXIT
  fi

  case ":$PATH:" in
    *":$bin_dir:"*) printf 'path: %s en PATH\n' "$bin_dir" ;;
    *) warn "$bin_dir no esta en PATH - agregalo al profile de tu shell" ;;
  esac

  local c
  for c in fzf kitty awk sort cksum tar; do
    command -v "$c" >/dev/null 2>&1 || warn "dependencia faltante: $c"
  done
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 \
    || warn "sin curl ni wget: no voy a poder descargar temas"

  ensure_themes
  printf '%s temas disponibles en %s\n' "$(theme_count)" "$THEMES_DIR"

  local kc_conf="${HOME}/.config/kitty/kitty.conf" sock_dir="${XDG_RUNTIME_DIR:-/tmp}"
  # si kitty.conf es un symlink (stow, dotfiles), escribir el destino y no el link
  if [[ -L "$kc_conf" ]]; then
    kc_conf="$(readlink -f -- "$kc_conf" 2>/dev/null || realpath -- "$kc_conf" 2>/dev/null || printf '%s\n' "$kc_conf")"
  fi
  if [[ -f "$kc_conf" ]] && grep -Eq '^[[:space:]]*allow_remote_control[[:space:]]+yes([[:space:]]|$)' "$kc_conf"; then
    cp -p -- "$kc_conf" "$kc_conf.tmp" 2>/dev/null || true
    if sed 's/^[[:space:]]*allow_remote_control[[:space:]][[:space:]]*yes/allow_remote_control socket-only/' "$kc_conf" > "$kc_conf.tmp" \
      && mv -f "$kc_conf.tmp" "$kc_conf"; then
      printf 'ipc de kitty: endurecido allow_remote_control yes -> socket-only (reinicia kitty)\n'
    else
      rm -f "$kc_conf.tmp"
    fi
  fi
  if [[ ! -f "$kc_conf" ]]; then
    warn "no existe $kc_conf - crealo antes de usar el preview en vivo"
  elif ! grep -Eq '^[[:space:]]*allow_remote_control[[:space:]]+(yes|socket-only)' "$kc_conf" \
     || ! grep -Eq '^[[:space:]]*listen_on[[:space:]]+.*kitty-theme-sync' "$kc_conf"; then
    warn "a kitty.conf le faltan las lineas de IPC para el preview en vivo:"
    printf '  allow_remote_control socket-only\n' >&2
    printf '  listen_on unix:%s/kitty-theme-sync\n' "$sock_dir" >&2
  else
    printf 'ipc de kitty: OK\n'
    if grep -Eq '^[[:space:]]*listen_on[[:space:]]+unix:/tmp/' "$kc_conf"; then
      warn "el socket de IPC vive en /tmp: con allow_remote_control socket-only, quien pueda conectarlo controla kitty"
      printf '  sugerido: listen_on unix:%s/kitty-theme-sync\n' "$sock_dir" >&2
    fi
  fi
  if [[ -f "$kc_conf" ]] && ! grep -Eq '^[[:space:]]*include[[:space:]]+.*current-theme\.conf' "$kc_conf"; then
    warn "kitty.conf no incluye current-theme.conf: el tema se guardaria pero no se aplicaria al reiniciar kitty"
    printf '  include current-theme.conf\n' >&2
  fi

  printf 'listo - ejecuta "%s" dentro de una ventana de kitty\n' "$dst"
}

do_refresh() {
  local before after failed=0
  mkdir -p "$THEMES_DIR"
  before="$(theme_count)"
  printf 'actualizando catalogo de temas...\n'
  fetch_collection "$DEXPOTA_URL" "dexpota/kitty-themes" || failed=1
  fetch_collection "$KITTY_THEMES_URL" "kovidgoyal/kitty-themes (oficial)" || failed=1
  after="$(theme_count)"
  local delta=$((after - before))
  (( delta >= 0 )) || delta=0
  if (( failed )); then
    warn "no pude actualizar todas las colecciones (catalogo: $before -> $after temas)"
    return 1
  fi
  printf 'catalogo al dia: %s -> %s temas (%s nuevos)\n' "$before" "$after" "$delta"
}

main() {
  check_deps
  ensure_tmp
  ensure_themes

  take_snapshot || die "sin IPC de kitty (¿hay una ventana abierta con allow_remote_control?)"

  trap restore_original INT TERM

  local list="$TMP/list.txt" disp="$TMP/display.txt"
  build_list "$list"
  [[ -s "$list" ]] || die "no hay temas en $THEMES_DIR"

  local pos=0 cur
  cur="$(detect_active)"
  if [[ -n "$cur" ]]; then
    pos="$(grep -nFx -- "$cur" "$list" 2>/dev/null)"
    pos="${pos%%:*}"
  fi
  mark_display "$list" "$disp" "$cur"

  local args
  local self_quoted
  self_quoted="$(printf '%q ' "$0")"
  KITTY_PICKER_HOST="${USER:-$(id -un)}@$(hostname -s 2>/dev/null || echo localhost)"
  export KITTY_PICKER_HOST
  KITTY_PICKER_VER="$(kitty --version 2>/dev/null)"
  export KITTY_PICKER_VER
  # El preview aplica el tema (ver do_preview). fzf lo ejecuta de forma
  # asincrona y mata el grupo de procesos al cambiar de foco, asi el cursor no
  # queda bloqueado esperando la respuesta de kitty @.
  args=(--height=100% --reverse --ansi
        --header='Enter: aplicar y guardar   Esc: cancelar y restaurar    ★ = tema activo'
        --color='hl:#f38ba8,fg+:#11111b,bg+:#f9e2af,hl+:#11111b,info:#89b4fa,marker:#a6e3a1,prompt:#89b4fa,spinner:#89b4fa,pointer:#f38ba8,header:#89b4fa,label:#89b4fa'
        --pointer='▶' --marker='◆'
        --preview "${self_quoted} --preview {}"
        --preview-window 'right:58%:wrap')
  if [[ "$pos" =~ ^[0-9]+$ ]] && (( pos >= 1 )) && fzf_has_pos; then
    args+=(--sync --bind "start:pos($pos)")
  fi

  local choice status theme_file
  choice="$(fzf "${args[@]}" < "$disp")"
  status=$?

  trap - INT TERM

  if [[ "$status" -eq 0 && -n "$choice" ]]; then
    unmark "$choice" choice
    resolve_theme "$choice" theme_file
    cp -f "$theme_file" "$STORED" \
      || { restore_original; die "no pude guardar el tema en $STORED"; }
    chmod 600 "$STORED" || warn "no pude restringir los permisos de $STORED"
    apply_theme_file "$theme_file"
    apply_configured || warn "no pude actualizar los colores configured de kitty"
    printf 'tema aplicado y guardado: %s\n' "$choice"
  else
    restore_original
    echo 'cancelado — colores originales restaurados'
  fi
}

case "${1:-}" in
  -h|--help|help) usage ;;
  install)        do_install ;;
  refresh)        do_refresh ;;
  --preview)      do_preview "$2" ;;
  --apply)        do_apply "$2" ;;
  *)
    if [[ ! -f "${BASH_SOURCE[0]:-}" ]]; then
      do_install
    else
      main
    fi ;;
esac
