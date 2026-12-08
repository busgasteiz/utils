#!/usr/bin/env bash
# frame_screenshots.sh
# Enmarca capturas del simulador con el marco PSD correspondiente al dispositivo
# y las escala al tamaño requerido por App Store Connect.
#
# - Capturas : directorio actual (*.png)
# - Marcos   : frames/ junto al propio script (*.psd)
# - Resultado: directorio actual (*_framed.png)
#
# Dispositivos soportados:
#   iPhone (6.3")    → 1206×2622
#   iPhone Duo        → 1398×2034 portrait / 2853×2007 landscape (App Store Connect)
#   iPad Pro 13"     → 2048×2732
#   iPad Air 13"     → 2048×2732
#   iPad Pro 11"     → 1668×2388
#   iPad (A16) 11"   → 1668×2388
#   (landscape: dimensiones invertidas)
#
# La correspondencia entre captura y marco se hace por similitud de tokens
# normalizados, sin depender de formato exacto (e.g. "13-inch" ↔ "13\"")
# ni de tokens de generación de chip (e.g. "M5") ausentes en los nombres
# de captura del simulador.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAMES_DIR="$SCRIPT_DIR/frames"
OUTPUT_DIR="."
BG_COLOR="white"

# ─── Validaciones ─────────────────────────────────────────────────────────────

if ! command -v magick &>/dev/null; then
    echo "❌  ImageMagick no encontrado. Instálalo con: brew install imagemagick"
    exit 1
fi

if [[ ! -d "$FRAMES_DIR" ]]; then
    echo "❌  No se encontró el directorio de marcos: $FRAMES_DIR/"
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# ─── Normalización de nombres ─────────────────────────────────────────────────
# Convierte a minúsculas, reemplaza 13"/11" por 13-inch/11-inch,
# elimina paréntesis y comprime espacios.

normalize_name() {
    local n
    n=$(echo "$1" | tr '[:upper:]' '[:lower:]')
    n="${n//\"/-inch}"
    n="${n//(/}"
    n="${n//)/}"
    n=$(echo "$n" | tr -s ' ')
    echo "$n"
}

# Devuelve 0 si todas las palabras de $1 aparecen en $2
words_contained_in() {
    local needle="$1" haystack="$2"
    for word in $needle; do
        [[ "$haystack" == *"$word"* ]] || return 1
    done
    return 0
}

# ─── Función: encontrar el PSD que corresponde a una captura ──────────────────
# Argumentos: <nombre_base_captura> <orientacion: Portrait|Landscape>

find_frame() {
    local screenshot_name="$1"
    local orientation="$2"
    local norm_ss
    norm_ss=$(normalize_name "$screenshot_name")
    local best="" best_score=0
    for psd in "$FRAMES_DIR"/*.psd; do
        [[ -f "$psd" ]] || continue
        local psd_base
        psd_base=$(basename "$psd" .psd)
        # Filtrar por orientación (Portrait / Landscape)
        [[ "$psd_base" == *"$orientation"* ]] || continue
        # Extraer el modelo del nombre del PSD (segmento antes del primer " - ")
        local device="${psd_base%% - *}"
        local norm_dev
        norm_dev=$(normalize_name "$device")
        # Eliminar tokens de generación de chip (m5, m4, a17…) que no aparecen en capturas del simulador
        norm_dev=$(echo "$norm_dev" | sed -E 's/(^|[[:space:]])m[0-9]+([[:space:]]|$)/ /g; s/(^|[[:space:]])a[0-9]+([[:space:]]|$)/ /g' | tr -s ' ' | sed 's/^ //;s/ $//')
        # Contar palabras del dispositivo que aparecen en la captura
        if words_contained_in "$norm_dev" "$norm_ss"; then
            local score
            score=$(echo "$norm_dev" | wc -w | tr -d ' ')
            if (( score > best_score )); then
                best="$psd"
                best_score="$score"
            fi
        fi
    done
    echo "$best"
}

# ─── Función: extraer info de capas del PSD ──────────────────────────────────
# Lee las capas del PSD y devuelve:
#   canvas_W canvas_H  screen_idx screen_w screen_h screen_x screen_y  frame_idx frame_x frame_y
# La capa "Screen" (GrayscaleAlpha etiquetada "Screen") define dónde va la captura
# y su canal alfa es la forma de la pantalla (esquinas redondeadas + corte del notch).
# El marco se dibuja sobre la captura (ver el paso de composición).

get_psd_layers() {
    local psd="$1"
    local canvas_w="" canvas_h=""
    local screen_idx="" screen_w="" screen_h="" screen_x="" screen_y=""
    local frame_idx="" frame_x="" frame_y=""

    while IFS='|' read -r idx label w h ox oy; do
        ox=$(echo "$ox" | tr -d '+')
        oy=$(echo "$oy" | tr -d '+')

        if [[ -z "$canvas_w" ]]; then
            canvas_w="$w"; canvas_h="$h"
        fi

        if [[ "$label" == "Screen" ]]; then
            screen_idx="$idx"; screen_w="$w"; screen_h="$h"; screen_x="$ox"; screen_y="$oy"
        elif [[ -n "$label" \
             && "$label" != "Status Bar" \
             && "$label" != "White Fill for Dark Mode" \
             && -z "$frame_idx" ]]; then
            frame_idx="$idx"; frame_x="$ox"; frame_y="$oy"
        fi
    done < <(magick identify -format "%[scene]|%[label]|%[w]|%[h]|%X|%Y\n" "$psd" 2>/dev/null)

    echo "$canvas_w $canvas_h $screen_idx $screen_w $screen_h $screen_x $screen_y $frame_idx $frame_x $frame_y"
}

app_store_target() {
    local psd_base="$1"   # nombre base del PSD elegido
    local orientation="$2"
    if [[ "$psd_base" == *"iPhone Duo"* ]]; then
        [[ "$orientation" == "Landscape" ]] && echo "2853x2007" || echo "1398x2034"
    elif [[ "$psd_base" == *"iPad Air"* ]]; then
        [[ "$orientation" == "Landscape" ]] && echo "2732x2048" || echo "2048x2732"
    elif [[ "$psd_base" == *"iPad Pro (M5) 13"* ]]; then
        [[ "$orientation" == "Landscape" ]] && echo "2732x2048" || echo "2048x2732"
    elif [[ "$psd_base" == *"iPad Pro (M5) 11"* ]]; then
        [[ "$orientation" == "Landscape" ]] && echo "2388x1668" || echo "1668x2388"
    elif [[ "$psd_base" == *"iPad (A16)"* ]]; then
        [[ "$orientation" == "Landscape" ]] && echo "2388x1668" || echo "1668x2388"
    else
        # iPhone: tamaño 6.3" (App Store Connect)
        [[ "$orientation" == "Landscape" ]] && echo "2622x1206" || echo "1206x2622"
    fi
}

# ─── Función: mover a la papelera de reciclaje ────────────────────────────────
# Usa Finder vía AppleScript. Devuelve 0 si el archivo se movió correctamente.

trash_file() {
    local src="$1"
    local abs_src escaped
    abs_src="$(cd "$(dirname "$src")" && pwd)/$(basename "$src")"
    # Escapar backslashes y comillas para incrustar en la cadena AppleScript
    escaped="${abs_src//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    osascript -e "tell application \"Finder\" to delete POSIX file \"$escaped\"" >/dev/null
}

# ─── Procesamiento ────────────────────────────────────────────────────────────

shopt -s nullglob
SCREENSHOTS=()
for f in *.png; do
    [[ "$f" == *_framed.png ]] && continue
    SCREENSHOTS+=("$f")
done

if [[ ${#SCREENSHOTS[@]} -eq 0 ]]; then
    echo "⚠️  No se encontraron archivos PNG en el directorio actual."
    exit 0
fi

echo "📸  Encontradas ${#SCREENSHOTS[@]} captura(s)."
echo ""

for SCREENSHOT in "${SCREENSHOTS[@]}"; do
    BASENAME=$(basename "$SCREENSHOT" .png)
    echo "▶  $SCREENSHOT"

    # Detectar orientación a partir de las dimensiones de la captura
    DIMS=$(magick identify -format "%wx%h" "$SCREENSHOT" 2>/dev/null)
    SS_W="${DIMS%%x*}"; SS_H="${DIMS##*x}"
    if (( SS_W > SS_H )); then
        ORIENTATION="Landscape"
    else
        ORIENTATION="Portrait"
    fi
    echo "   🔍  Orientación detectada: $ORIENTATION (${SS_W}×${SS_H})"

    # Buscar marco correspondiente (dispositivo + orientación)
    FRAME_PSD=$(find_frame "$BASENAME" "$ORIENTATION")
    if [[ -z "$FRAME_PSD" ]]; then
        echo "   ⚠️  Sin marco coincidente en $FRAMES_DIR/ — omitiendo."
        echo ""
        continue
    fi
    echo "   🖼   Marco: $FRAME_PSD"

    # Determinar tamaño objetivo App Store Connect
    TARGET=$(app_store_target "$(basename "$FRAME_PSD" .psd)" "$ORIENTATION")
    echo "   🎯  Target App Store: ${TARGET}"

    # ── Screen layer: su canal alfa es la forma exacta de la pantalla
    read -r CANVAS_W CANVAS_H SCREEN_IDX SCREEN_W SCREEN_H SCREEN_X SCREEN_Y FRAME_IDX FRAME_X FRAME_Y \
        <<< "$(get_psd_layers "$FRAME_PSD")"

    if [[ -z "$SCREEN_IDX" || -z "$SCREEN_W" ]]; then
        echo "   ❌  No se pudieron leer las capas del PSD — omitiendo."
        echo ""
        continue
    fi
    echo "   📐  Canvas: ${CANVAS_W}×${CANVAS_H} | Pantalla: ${SCREEN_W}×${SCREEN_H} @ +${SCREEN_X}+${SCREEN_Y}"

    # Reescalar la captura al área de pantalla si es necesario
    SRC="$SCREENSHOT"
    if [[ "$SS_W" != "$SCREEN_W" || "$SS_H" != "$SCREEN_H" ]]; then
        echo "   ↔️   Reescalando captura de ${SS_W}×${SS_H} a ${SCREEN_W}×${SCREEN_H}"
        SRC="$TMP_DIR/resized.png"
        magick "$SCREENSHOT" -resize "${SCREEN_W}x${SCREEN_H}!" "$SRC"
    fi

    COMPOSITE="$TMP_DIR/composite.png"

    if [[ "$FRAME_IDX" -gt "$SCREEN_IDX" ]]; then
        # Marco por encima de la pantalla (p. ej. iPad Pro / iPad Air / iPad A16):
        # la captura va DETRÁS del marco. En vez de reconstruir el marco capa a capa
        # (lo que se pierde la capa de fondo del PSD), se usa el PSD aplanado con el
        # área de pantalla transparente (agujereada) para que la captura se vea a
        # través de ella. El área de pantalla se detecta por el gris claro del
        # placeholder de la capa de fondo (umbral de luminosidad).
        FLAT="$TMP_DIR/flat.png"
        magick "$FRAME_PSD" -flatten "$FLAT"
        magick "$FLAT" -alpha off -colorspace gray -threshold 40% "$TMP_DIR/cutout.png"
        magick "$TMP_DIR/cutout.png" -channel A -negate "$TMP_DIR/cutout_inv.png"
        FRAME_NO_SCREEN="$TMP_DIR/frame_no_screen.png"
        magick "$FLAT" "$TMP_DIR/cutout_inv.png" -compose CopyOpacity -composite "$FRAME_NO_SCREEN"

        magick -size "${CANVAS_W}x${CANVAS_H}" canvas:none \
            "$SRC" -geometry "+${SCREEN_X}+${SCREEN_Y}" -composite \
            "$FRAME_NO_SCREEN" -composite \
            "$COMPOSITE"
    else
        # Pantalla por encima del marco (p. ej. iPhone / iPhone Duo): recortar la
        # captura a la forma real de la pantalla (esquinas redondeadas + corte del
        # dynamic island) usando el canal alfa de la capa Screen.
        SCREEN_ALPHA="$TMP_DIR/screen_alpha.png"
        magick "${FRAME_PSD}[${SCREEN_IDX}]" -alpha extract "$SCREEN_ALPHA"
        MASKED="$TMP_DIR/ss_masked.png"
        magick "$SRC" "$SCREEN_ALPHA" -compose copy_opacity -composite "$MASKED"

        # Componer: el marco aplanado (con bezel, notch y cámara intactos) como base
        # y la captura recortada encima, para que el marco siga visible alrededor de ella.
        magick "${FRAME_PSD}" -flatten \
            "$MASKED" -geometry "+${SCREEN_X}+${SCREEN_Y}" -composite \
            "$COMPOSITE"
    fi

    # Escalar al tamaño App Store Connect del dispositivo
    OUT_FILE="${BASENAME}_framed.png"
    magick "$COMPOSITE" \
        -resize "$TARGET" \
        -background "$BG_COLOR" \
        -gravity Center \
        -extent "$TARGET" \
        "$OUT_FILE"

    echo "   ✅  → $OUT_FILE (${TARGET})"

    # Mover el original a la papelera de reciclaje
    if trash_file "$SCREENSHOT"; then
        echo "   🗑️  Origen movido a la papelera: $SCREENSHOT"
    else
        echo "   ⚠️   No se pudo mover el original a la papelera: $SCREENSHOT"
    fi
    echo ""
done

echo "🎉  Listo."
