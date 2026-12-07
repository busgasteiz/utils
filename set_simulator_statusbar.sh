#!/usr/bin/env bash
# set_simulator_statusbar.sh
# Aplica una configuración de status bar a todos los simuladores de iOS en ejecución.

set -euo pipefail

# ─── Obtener simuladores iOS en ejecución (formato: "Nombre|UDID") ────────────

BOOTED_DEVICES=()
while IFS= read -r entry; do
    BOOTED_DEVICES+=("$entry")
done < <(
    xcrun simctl list devices booted --json \
    | jq -r '.devices
             | to_entries[]
             | select(.key | contains("iOS"))
             | .value[]
             | select(.state == "Booted")
             | "\(.name)|\(.udid)"'
)

if [[ ${#BOOTED_DEVICES[@]} -eq 0 ]]; then
    echo "⚠️  No hay simuladores de iOS en ejecución."
    exit 0
fi

echo "📱  Simuladores iOS activos: ${#BOOTED_DEVICES[@]}"
echo ""

# ─── Determinar la hora a fijar ───────────────────────────────────────────────

if [[ -z "${1:-}" ]]; then
    CURRENT_TIME=$(date +%-H:%M)
    echo "🕐  Hora fijada (sistema): $CURRENT_TIME"
elif [[ "$1" =~ ^[0-9]{1,2}:[0-9]{2}$ ]]; then
    # 10# previene la interpretación octal cuando el componente lleva 0 inicial
    # (p. ej. minutos "08" harían fallar la aritmética sin él).
    HOUR=$((10#${1%%:*}))
    MINUTE=$((10#${1##*:}))

    if [[ "$HOUR" -gt 23 || "$MINUTE" -gt 59 ]]; then
        echo "❌  Error: '$1' no es una hora válida (hora 0-23, minutos 0-59)." >&2
        exit 1
    fi

    # simctl no acepta horas donde la hora o los minutos son 00 (falla con
    # "Invalid, non-ISO date/time string"); detectarlo aquí con un mensaje claro.
    if [[ "$HOUR" -eq 0 || "$MINUTE" -eq 0 ]]; then
        echo "❌  Error: simctl no acepta '$1'." >&2
        echo "    Solo acepta H:mm/HH:MM donde ni la hora ni los minutos son 00" >&2
        echo "    (p. ej. 10:01, no 10:00)." >&2
        exit 1
    fi

    CURRENT_TIME="$1"
    echo "🕐  Hora fijada (parámetro): $CURRENT_TIME"
else
    CURRENT_TIME=$(date +%-H:%M)
    echo "🕐  Hora fijada (sistema): $CURRENT_TIME"
fi
echo ""

# ─── Aplicar configuración de status bar a cada simulador ─────────────────────

for entry in "${BOOTED_DEVICES[@]}"; do
    NAME="${entry%%|*}"
    UDID="${entry##*|}"

    echo "▶  $NAME ($UDID)"

    xcrun simctl status_bar "$UDID" override \
        --time "$CURRENT_TIME" \
        --dataNetwork wifi \
        --wifiMode active \
        --wifiBars 3 \
        --cellularMode active \
        --cellularBars 4 \
        --batteryState discharging \
        --batteryLevel 100

    echo "   ✅  Status bar configurada."
    echo ""
done

echo "🎉  Listo."
