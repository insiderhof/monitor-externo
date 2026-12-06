#!/usr/bin/env bash
# Checagem dos domínios de FORA do servidor (roda no GitHub Actions, ver .github/workflows/dominios-de-fora.yml).
#   verificar.sh <dominios.yml> <arquivo de estado>
# Avisa no Telegram quando um endereço falha em 2 rodadas seguidas e quando volta (uma mensagem por rodada,
# juntando tudo o que mudou). Sem TELEGRAM_BOT_TOKEN, só mostra a mensagem (teste local).
# Estado: uma linha por endereço "url falhas_seguidas avisado". Só é gravado depois que o aviso sai; se o
# Telegram falhar, a rodada seguinte tenta de novo.
set -uo pipefail
LISTA="$1"; ESTADO="$2"
mkdir -p "$(dirname "$ESTADO")"; touch "$ESTADO"

# "url projeto servico", um por alvo do dominios.yml (mesmo arquivo do Prometheus)
ALVOS=$(awk '
  match($0, /https:\/\/[^'"'"'" ,\]]+/) { url = substr($0, RSTART, RLENGTH) }
  /projeto:/ && url != "" {
    p = $0; sub(/.*projeto:[ ]*/, "", p); sub(/[ ,}].*/, "", p)
    s = $0; sub(/.*servico:[ ]*/, "", s); sub(/[ ,}].*/, "", s)
    print url, p, s; url = ""
  }' "$LISTA")
[ -n "$ALVOS" ] || { echo "Nenhum alvo em $LISTA"; exit 1; }

# Sem internet no próprio runner, a rodada não conta (senão todos "cairiam" juntos)
if ! curl -sS -o /dev/null --max-time 10 https://www.google.com; then
  echo "O runner está sem internet: rodada ignorada."; exit 0
fi

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }
NOVO=$(mktemp); CAIU=""; VOLTOU=""
while read -r url projeto servico; do
  code=$(curl -sS -L -o /dev/null --max-time 20 --retry 1 --retry-delay 5 -A monitor-externo \
         -w '%{http_code}' "$url" 2>/dev/null) || true
  [ -n "$code" ] || code=000
  read -r falhas avisado < <(awk -v u="$url" '$1 == u { print $2, $3; f = 1 } END { if (!f) print 0, 0 }' "$ESTADO")
  if [[ "$code" =~ ^2 ]]; then
    [ "$avisado" = 1 ] && VOLTOU+="• $projeto / $servico: $(esc "$url")"$'\n'
    falhas=0; avisado=0
  else
    falhas=$((falhas + 1))
    if [ "$falhas" -ge 2 ] && [ "$avisado" = 0 ]; then
      CAIU+="• $projeto / $servico: $(esc "$url") (HTTP $code)"$'\n'; avisado=1
    fi
  fi
  echo "$url $falhas $avisado" >> "$NOVO"
  printf '%s  %-55s falhas seguidas: %s\n' "$code" "$url" "$falhas"
done <<<"$ALVOS"

MSG=""
[ -n "$CAIU" ] && MSG+="🚨 <b>Fora do ar (visto de fora do servidor)</b>"$'\n'"$CAIU"
[ -n "$VOLTOU" ] && MSG+="${MSG:+$'\n'}✅ <b>Voltou (visto de fora do servidor)</b>"$'\n'"$VOLTOU"
if [ -n "$MSG" ]; then
  MSG+=$'\n'"Teste do GitHub Actions, a cada 5 min. Painel: https://grafana.insiderhof.com.br/d/central-visao-geral"
  if [ -z "${TELEGRAM_BOT_TOKEN:-}" ]; then
    echo "--- (sem TELEGRAM_BOT_TOKEN: mensagem não enviada) ---"; echo "$MSG"
  elif ! curl -sS --fail -o /dev/null -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
         --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" --data-urlencode "text=$MSG" \
         --data-urlencode "parse_mode=HTML" --data-urlencode "disable_web_page_preview=true"; then
    echo "::error::Telegram não aceitou a mensagem; o estado não muda e a próxima rodada tenta de novo"
    rm -f "$NOVO"; exit 1
  fi
fi
mv "$NOVO" "$ESTADO"
