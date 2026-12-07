# monitor-externo

Testa os sites e APIs de produção **de fora do servidor**, a cada 5 minutos, pelo GitHub Actions, e os
**fluxos críticos** (entrar, abrir a tela, gerar o PDF...) com contas de teste a cada 15 minutos.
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

## Fluxos vistos de fora

[`fluxos.sh`](fluxos.sh), workflow [`.github/workflows/fluxos-de-fora.yml`](.github/workflows/fluxos-de-fora.yml), a
cada 15 min. Mesmo aviso dos domínios (2 rodadas seguidas com falha e a volta), com o passo que falhou e o código
HTTP. O resumo de cada rodada (fluxo, resultado, tempo) fica na página da execução no Actions. Na produção, o
mesmo caminho conta nas metas de saúde do painel central (Grafana, "Metas de saúde").

| Fluxo | O que faz | Secrets |
|---|---|---|
| InsiderHOF: login do aluno e aula | entra como o aluno de teste, lê o perfil e o resumo de estudo e lista as aulas de um módulo | `INSIDERHOF_ALUNO_EMAIL`, `INSIDERHOF_ALUNO_SENHA`, `INSIDERHOF_AULA_MODULO` |
| InsiderHOF: checkout | abre a página de checkout de uma oferta e a configuração do gateway (nada é comprado) | `INSIDERHOF_CHECKOUT_URL` |
| eVidro: orçamento e PDF | entra na vidraçaria de teste; uma vez por hora gera um orçamento (cópia do modelo, fica como rascunho); em toda rodada gera o PDF | `EVIDRO_EMAIL`, `EVIDRO_SENHA`, `EVIDRO_ORCAMENTO_MODELO` |
| Tarefas: tela Hoje | lê a tela Hoje com uma chave do Tarefas | `TAREFAS_CHAVE` |

Fluxo sem os seus secrets é **pulado** (aparece como "pulado" no log, sem aviso). O repositório é público:
credenciais **só** como secrets (*Settings > Secrets and variables > Actions*), nunca em arquivo; o script não
mostra corpo de resposta, e-mail, senha nem token no log (os tokens de login são mascarados).

Como preencher:

- **Aluno de teste do InsiderHOF:** no adm do tenant, cadastrar um aluno com nome começando por `[TESTE]` e um
  e-mail só para isso, com acesso a um curso (sem venda: acesso manual). `INSIDERHOF_AULA_MODULO` é o trecho
  `<módulo>/<turmas>` da chamada `class/module/<módulo>/<turmas>/<id do aluno>` que o app faz ao abrir o módulo
  (aba Rede do navegador, logado como o aluno de teste). O teste não usa o "aula aberta" (não conta nos painéis
  de negócio), mas o login conta em `business_logins_total` (cerca de 96 por dia no tenant do aluno).
- **Checkout:** `INSIDERHOF_CHECKOUT_URL` = endereço da página de checkout de uma oferta que fica à venda (por
  exemplo `https://<domínio>/sale/checkout/data/<lista>/-`). Se a oferta sair do ar, troque o secret.
- **Vidraçaria de teste do eVidro:** criada no adm do eVidro (nome começando por `[TESTE]`, assinatura que não
  vence), com um usuário e um orçamento com itens; o id dele vai em `EVIDRO_ORCAMENTO_MODELO`. Ela acumula ~24
  rascunhos por dia: apague quando quiser.
- **Tarefas:** no Tarefas, em Chaves, criar uma chave de escopo hermes chamada `monitor-externo` e salvar em
  `TAREFAS_CHAVE` (dá para revogar a qualquer momento ali mesmo).

Para testar na hora: *Actions > Fluxos vistos de fora > Run workflow*. Na sua máquina (só mostra a mensagem,
com os secrets exportados no terminal):

```bash
./fluxos.sh /tmp/estado-fluxos.txt   # rode duas vezes: avisa o que falhou nas duas
```
