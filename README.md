# monitor-externo

Testa os sites e APIs de produção **de fora do servidor**, a cada 5 minutos, pelo GitHub Actions.
Avisa no Telegram quando um endereço falha em **2 rodadas seguidas** e quando **volta**: uma mensagem por
rodada com tudo o que mudou, sem repetir enquanto continuar fora. Se o próprio runner estiver sem internet,
a rodada é ignorada.

- Lista de endereços: [`dominios.yml`](dominios.yml) (um alvo por bloco, com `projeto` e `servico`).
- Teste: [`verificar.sh`](verificar.sh). Workflow: [`.github/workflows/dominios-de-fora.yml`](.github/workflows/dominios-de-fora.yml).
- O estado entre rodadas (falhas seguidas e quem já foi avisado) fica no cache do Actions.
- Uma vez a cada 30 dias o workflow faz um commit vazio: o GitHub desliga o agendamento de repositório
  público que passa 60 dias sem atividade.

## Configurar

Cadastre em *Settings > Secrets and variables > Actions*:

- `TELEGRAM_BOT_TOKEN`
- `TELEGRAM_CHAT_ID`

Sem eles, cada rodada só deixa um aviso no log. Para testar na hora: *Actions > Dominios vistos de fora > Run workflow*.

## Testar na sua máquina (só mostra a mensagem)

```bash
./verificar.sh dominios.yml /tmp/estado.txt   # rode duas vezes: avisa o que falhou nas duas
```
