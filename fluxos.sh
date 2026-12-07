#!/usr/bin/env bash
# Testes de FLUXO de fora do servidor (roda no GitHub Actions, ver .github/workflows/fluxos-de-fora.yml).
#   fluxos.sh <arquivo de estado>
# Cada fluxo faz o caminho de uma pessoa (entrar, abrir a tela, gerar o PDF...) com uma conta de TESTE cujas
# credenciais vêm só dos secrets do repositório. Fluxo sem os secrets dele é pulado (não conta como falha).
# Aviso no Telegram igual ao dos domínios: em 2 rodadas seguidas com falha e quando volta (uma mensagem por
# rodada). Sem TELEGRAM_BOT_TOKEN, só mostra a mensagem (teste local).
#
# O repositório é público: nada de corpo de resposta, e-mail, token ou senha no log. Só o passo que falhou, o
# código HTTP e o tempo. O token de cada login é mascarado (::add-mask::) antes de qualquer uso.
set -uo pipefail
ESTADO="$1"
mkdir -p "$(dirname "$ESTADO")"; touch "$ESTADO"

UA='monitor-externo (fluxos)'
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mascara() { [ -n "${GITHUB_ACTIONS:-}" ] && [ -n "$1" ] && echo "::add-mask::$1"; return 0; }

# req <método> <url> [token] [corpo json] -> grava o corpo em $TMP/corpo e devolve "código tempo" em $R
req() {
  local metodo="$1" url="$2" token="${3:-}" corpo="${4:-}" args=()
  args=(-sSL -o "$TMP/corpo" -D "$TMP/cab" -w '%{http_code} %{time_total}' --max-time 40 -A "$UA" -X "$metodo")
  [ -n "$token" ] && args+=(-H @"$TMP/auth")
  [ -n "$token" ] && printf 'Authorization: Bearer %s\n' "$token" > "$TMP/auth"
  [ -n "$corpo" ] && args+=(-H 'Content-Type: application/json' --data-binary @"$TMP/envio") && printf '%s' "$corpo" > "$TMP/envio"
  R=$(curl "${args[@]}" "$url" 2>/dev/null) || R="000 0"
  rm -f "$TMP/auth" "$TMP/envio"
  CODIGO=${R%% *}; TEMPO=${R#* }
}
ok2xx() { [[ "$CODIGO" =~ ^2 ]]; }
# tempo total do fluxo (soma dos passos)
soma() { TOTAL=$(awk -v a="$TOTAL" -v b="$TEMPO" 'BEGIN { printf "%.2f", a + b }'); }

# ---------- InsiderHOF: login do aluno de teste e aula abrindo ----------
# Secrets: INSIDERHOF_ALUNO_EMAIL, INSIDERHOF_ALUNO_SENHA, INSIDERHOF_AULA_MODULO ("<módulo>/<turmas>", o mesmo
# trecho do endereço que o app usa para listar as aulas do módulo; ver README). Opcional: INSIDERHOF_API.
# Não chama o "aula aberta" (/class/:id/open): esse conta nos painéis de negócio.
fluxo_insiderhof_aula() {
  [ -n "${INSIDERHOF_ALUNO_EMAIL:-}" ] && [ -n "${INSIDERHOF_ALUNO_SENHA:-}" ] && [ -n "${INSIDERHOF_AULA_MODULO:-}" ] || return 2
  local api="${INSIDERHOF_API:-https://api.insiderhof.com.br}" corpo token id
  corpo=$(jq -cn --arg e "$INSIDERHOF_ALUNO_EMAIL" --arg s "$INSIDERHOF_ALUNO_SENHA" '{email: $e, password: $s, deviceClass: "desktop"}')
  req POST "$api/auth/login" "" "$corpo"; soma
  ok2xx || { DETALHE="login: HTTP $CODIGO"; return 1; }
  token=$(jq -r 'if type == "string" then . else (.access_token // empty) end' "$TMP/corpo" 2>/dev/null || tr -d '"\r\n' < "$TMP/corpo")
  mascara "$token"
  [ -n "$token" ] || { DETALHE="login: resposta sem token"; return 1; }
  req GET "$api/auth/profile" "$token"; soma
  ok2xx || { DETALHE="perfil: HTTP $CODIGO"; return 1; }
  id=$(jq -r '.id // .userId // empty' "$TMP/corpo" 2>/dev/null)
  [[ "$id" =~ ^[0-9]+$ ]] || { DETALHE="perfil: resposta sem id"; return 1; }
  req GET "$api/class/me/summary" "$token"; soma
  ok2xx || { DETALHE="resumo de estudo: HTTP $CODIGO"; return 1; }
  req GET "$api/class/module/${INSIDERHOF_AULA_MODULO}/$id" "$token"; soma
  ok2xx || { DETALHE="aulas do módulo: HTTP $CODIGO"; return 1; }
  jq -e 'type == "array" and length > 0' "$TMP/corpo" >/dev/null 2>&1 || { DETALHE="aulas do módulo: lista vazia (aluno sem acesso?)"; return 1; }
  return 0
}

# ---------- InsiderHOF: checkout aberto, sem pagar ----------
# Secret: INSIDERHOF_CHECKOUT_URL (página do checkout de uma oferta à venda). Nada é comprado nem criado.
fluxo_insiderhof_checkout() {
  [ -n "${INSIDERHOF_CHECKOUT_URL:-}" ] || return 2
  local api="${INSIDERHOF_API:-https://api.insiderhof.com.br}" dominio
  req GET "$INSIDERHOF_CHECKOUT_URL"; soma
  ok2xx || { DETALHE="página do checkout: HTTP $CODIGO"; return 1; }
  grep -q 'fn-wrap fc' "$TMP/corpo" || { DETALHE="página do checkout sem o formulário de pagamento"; return 1; }
  dominio=$(sed -E 's#^https?://([^/:]+).*#\1#' <<<"$INSIDERHOF_CHECKOUT_URL")
  req GET "$api/tenant-payment-gateway/public-config?domain=$dominio"; soma
  ok2xx || { DETALHE="configuração do gateway: HTTP $CODIGO"; return 1; }
  jq -e '((.gatewayPublicKey // "") != "") or ((.international.gatewayPublicKey // "") != "")' "$TMP/corpo" >/dev/null 2>&1 \
    || { DETALHE="tenant sem chave pública de gateway (o checkout não consegue cobrar)"; return 1; }
  return 0
}

# ---------- eVidro: orçamento e PDF na vidraçaria de teste ----------
# Secrets: EVIDRO_EMAIL, EVIDRO_SENHA (usuário da vidraçaria de teste) e EVIDRO_ORCAMENTO_MODELO (id de um
# orçamento dela, com itens). Na primeira rodada de cada hora gera um orçamento novo (cópia do modelo, fica
# como rascunho); nas outras, abre o modelo. Nas duas, gera o PDF. Opcional: EVIDRO_API.
fluxo_evidro_orcamento() {
  [ -n "${EVIDRO_EMAIL:-}" ] && [ -n "${EVIDRO_SENHA:-}" ] && [ -n "${EVIDRO_ORCAMENTO_MODELO:-}" ] || return 2
  local api="${EVIDRO_API:-https://api.evidro.com.br}" corpo token id="$EVIDRO_ORCAMENTO_MODELO"
  corpo=$(jq -cn --arg e "$EVIDRO_EMAIL" --arg s "$EVIDRO_SENHA" '{email: $e, password: $s}')
  req POST "$api/auth/login" "" "$corpo"; soma
  ok2xx || { DETALHE="login: HTTP $CODIGO"; return 1; }
  token=$(jq -r '.access_token // empty' "$TMP/corpo" 2>/dev/null)
  mascara "$token"
  [ -n "$token" ] || { DETALHE="login: resposta sem token"; return 1; }
  if [ "$((10#$(date -u +%M)))" -lt 15 ]; then
    req POST "$api/orcamento/$EVIDRO_ORCAMENTO_MODELO/duplicar" "$token" '{}'; soma
    ok2xx || { DETALHE="gerar orçamento: HTTP $CODIGO"; return 1; }
    id=$(jq -r '.id // empty' "$TMP/corpo" 2>/dev/null)
    [[ "$id" =~ ^[0-9]+$ ]] || { DETALHE="gerar orçamento: resposta sem id"; return 1; }
  else
    req GET "$api/orcamento/$id" "$token"; soma
    ok2xx || { DETALHE="abrir orçamento: HTTP $CODIGO"; return 1; }
  fi
  req GET "$api/orcamento/$id/pdf" "$token"; soma
  ok2xx || { DETALHE="PDF: HTTP $CODIGO"; return 1; }
  [ "$(head -c 4 "$TMP/corpo")" = '%PDF' ] || { DETALHE="PDF: a resposta não é um PDF"; return 1; }
  return 0
}

# ---------- Tarefas: tela Hoje ----------
# Secret: TAREFAS_CHAVE (chave "tdj_" criada no Tarefas, em Chaves). Opcional: TAREFAS_URL.
fluxo_tarefas_hoje() {
  [ -n "${TAREFAS_CHAVE:-}" ] || return 2
  local url="${TAREFAS_URL:-https://tarefas.carlosdj.com.br}"
  req GET "$url/api/hoje" "$TAREFAS_CHAVE"; soma
  ok2xx || { DETALHE="GET /api/hoje: HTTP $CODIGO"; return 1; }
  jq -e 'type == "object"' "$TMP/corpo" >/dev/null 2>&1 || { DETALHE="GET /api/hoje: resposta não é JSON"; return 1; }
  return 0
}

FLUXOS=(
  "insiderhof-aula|InsiderHOF: login do aluno e aula|fluxo_insiderhof_aula"
  "insiderhof-checkout|InsiderHOF: checkout (sem pagar)|fluxo_insiderhof_checkout"
  "evidro-orcamento|eVidro: orçamento e PDF|fluxo_evidro_orcamento"
  "tarefas-hoje|Tarefas: tela Hoje|fluxo_tarefas_hoje"
)

# Sem internet no próprio runner, a rodada não conta
if ! curl -sS -o /dev/null --max-time 10 https://www.google.com; then
  echo "O runner está sem internet: rodada ignorada."; exit 0
fi

RESUMO="${GITHUB_STEP_SUMMARY:-/dev/null}"
printf '| Fluxo | Resultado | Tempo |\n|---|---|---|\n' >> "$RESUMO"
NOVO=$(mktemp); CAIU=""; VOLTOU=""
for f in "${FLUXOS[@]}"; do
  IFS='|' read -r chave nome funcao <<<"$f"
  DETALHE=""; TOTAL=0
  "$funcao"; rc=$?
  read -r falhas avisado < <(awk -v u="$chave" '$1 == u { print $2, $3; f = 1 } END { if (!f) print 0, 0 }' "$ESTADO")
  case $rc in
    2) printf '%-22s pulado (faltam os secrets dele)\n' "$chave"
       printf '| %s | pulado (sem secrets) | - |\n' "$nome" >> "$RESUMO"
       echo "$chave $falhas $avisado" >> "$NOVO"; continue ;;
    0) [ "$avisado" = 1 ] && VOLTOU+="• $nome"$'\n'
       falhas=0; avisado=0; res="ok" ;;
    *) falhas=$((falhas + 1)); res="FALHOU: $DETALHE"
       if [ "$falhas" -ge 2 ] && [ "$avisado" = 0 ]; then CAIU+="• $nome: $DETALHE"$'\n'; avisado=1; fi ;;
  esac
  echo "$chave $falhas $avisado" >> "$NOVO"
  printf '%-22s %s  (%s s, falhas seguidas: %s)\n' "$chave" "$res" "$TOTAL" "$falhas"
  printf '| %s | %s | %s s |\n' "$nome" "$res" "$TOTAL" >> "$RESUMO"
done

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }
MSG=""
[ -n "$CAIU" ] && MSG+="🚨 <b>Fluxo falhando (visto de fora do servidor)</b>"$'\n'"$(esc "$CAIU")"$'\n'
[ -n "$VOLTOU" ] && MSG+="${MSG:+$'\n'}✅ <b>Fluxo voltou (visto de fora do servidor)</b>"$'\n'"$(esc "$VOLTOU")"$'\n'
if [ -n "$MSG" ]; then
  MSG+=$'\n'"Teste do GitHub Actions, a cada 15 min. Painel: https://grafana.insiderhof.com.br/d/metas-de-saude"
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
