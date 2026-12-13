# hermes-raspberry-pi

**Versão atual:** 1.0.10

**Hermes Agent auto-hospedado em um Raspberry Pi 3B+: um assistente de IA com o qual você
conversa pelo Telegram, com memória local e um navegador Chromium local para pesquisa na
web — sem APIs de busca de terceiros, e sua memória nunca sai do Pi. Apenas os prompts
vão para o provedor de LLM que você escolher.**

[![Versão: 1.0.10](https://img.shields.io/badge/Vers%C3%A3o-1.0.10-blue?style=flat-square)](#como-citar) [![Plataforma: Raspberry Pi 3B+](https://img.shields.io/badge/Plataforma-Raspberry%20Pi%203B%2B-C51A4A?style=flat-square&logo=raspberry-pi&logoColor=white)](#passo-a-passo-da-instalação) [![SO: Raspberry Pi OS 64 bits](https://img.shields.io/badge/SO-Raspberry%20Pi%20OS%20(64%20bits)-C51A4A?style=flat-square&logo=raspberry-pi&logoColor=white)](#1--gravar-o-raspberry-pi-os-64-bits) [![Docker: compose](https://img.shields.io/badge/Docker-compose-2496ED?style=flat-square&logo=docker&logoColor=white)](docker-compose.yml) [![Telegram: bot](https://img.shields.io/badge/Telegram-bot-26A5E4?style=flat-square&logo=telegram&logoColor=white)](#passo-a-passo-da-instalação) [![Notion: MCP](https://img.shields.io/badge/Notion-MCP-000000?style=flat-square&logo=notion&logoColor=white)](#integração-com-o-notion) [![Python: 3](https://img.shields.io/badge/Python-3-3776AB?style=flat-square&logo=python&logoColor=white)](browser/browser_server.py) [![Bash: instalador](https://img.shields.io/badge/Bash-instalador-4EAA25?style=flat-square&logo=gnubash&logoColor=white)](install.sh) [![Código: MIT](https://img.shields.io/badge/Código-MIT-3da639?style=flat-square&logo=opensourceinitiative&logoColor=white)](LICENSE)

- Gateway do Telegram (lista de permissão para dois usuários)
- Integração opcional com o Notion (leia/escreva suas páginas e bancos de dados pelo Telegram)
- Memória e skills armazenadas localmente no Pi
- Navegador Chromium local para pesquisa na web (sem APIs de terceiros)
- LLM via OpenRouter (padrão: Liquid AI LFM3-1.7B, plano gratuito) ou Anthropic
- Fallback opcional para o Nemotron 3.5 Lightning na NVIDIA quando o modelo principal falha (ex.: créditos esgotados)
- Backup opcional de memórias, skills e agentes em um repositório privado do GitHub, de hora em hora, na instalação e no desligamento (desligado por padrão; push em repositório público é bloqueado)
- Agentes agendados: coloque uma pasta em `cron/jobs/` e o Hermes a executa em um
  horário definido e envia o resultado para o Telegram

**Hardware e SO alvo:** Raspberry Pi 3B+ (1 GB de RAM) rodando **Raspberry Pi OS
(64 bits)**, o sistema operacional em que este projeto foi construído e testado. O
Raspberry Pi OS de 32 bits não funciona (a imagem do Hermes e o Chromium do Playwright
são apenas 64 bits). Placas mais novas com mais RAM (Pi 4/5) terão desempenho melhor.

O instalador pergunta tudo o que precisa e pode rodar de duas formas: diretamente no
Pi (local) ou do seu notebook via SSH (remoto). Ele só precisa de acesso de saída à
internet, sem portas de entrada. O Hermes inicia automaticamente no boot e sobrevive a
quedas de energia.

## Sumário

- [Arquitetura](#arquitetura)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Acessando o Raspberry Pi via SSH](#acessando-o-raspberry-pi-via-ssh)
- [Passo a passo da instalação](#passo-a-passo-da-instalação)
- [Integração com o Notion](#integração-com-o-notion)
- [Agentes agendados (cron)](#agentes-agendados-cron)
- [Backup no GitHub](#backup-no-github)
- [Revisão de segurança](#revisão-de-segurança)
- [Memória e desligamento](#memória-e-desligamento)
- [Atualizando o Hermes](#atualizando-o-hermes)
- [Resiliência a reinicializações e quedas de energia](#resiliência-a-reinicializações-e-quedas-de-energia)
- [Logs](#logs)
- [Versionamento](#versionamento)
- [Desenvolvimento e qualidade](#desenvolvimento-e-qualidade)
- [Licença](#licença)
- [Como citar](#como-citar)
- [Contribuindo](#contribuindo)
- [Contribuidores](#contribuidores-2)

---

## Arquitetura

```
Telegram ──► Hermes Gateway (Docker) ──► API do LLM (Anthropic / OpenRouter, fallback NVIDIA)
  (texto)        │                           │
                 ├── ~/.hermes/state.db       ├── Servidor de navegador (localhost:5555)
                 │   (SQLite, por sessão)     │   Playwright + Chromium + Xvfb
                 │                           │
                 ├── ~/.hermes/memories       └── DuckDuckGo / busca direta
                 │   (local, só no dispositivo)
                 │
                 ├── Servidor MCP do Notion (opcional) ──► API do Notion
                 │
                 └── Agentes agendados (hermes cron, jobs em cron/jobs/) ──► Telegram
```

Dois processos separados rodam lado a lado:
1. **Hermes** no Docker (`docker-compose up -d`)
2. **Servidor de navegador** como serviço systemd (`browser_server.py` na porta 5555)

O Hermes chama o servidor de navegador pela ferramenta embutida `http_request`,
guiado por um arquivo de skill que ensina o contrato da API.

---

## Estrutura do repositório

```
hermes-raspberry-pi/
├── README.md
├── install.sh                   ← execute uma vez em um Pi novo
├── .env.example                 ← copie para .env e preencha os segredos
├── docker-compose.yml
├── Makefile                     ← atalhos: make bump_patch / bump_minor / bump_major
├── .bumpversion.cfg             ← configuração do bumpversion (versão atual do projeto)
├── config/
│   ├── config.yaml.template     ← copiado para ~/.hermes/config.yaml
│   ├── notion-mcp.yaml.template ← bloco MCP do Notion, adicionado só quando NOTION_TOKEN está definido
│   ├── fallback-nvidia.yaml.template ← fallback Nemotron, adicionado só quando NVIDIA_API_KEY está definido
│   ├── skill-notion.md          ← copiado para ~/.hermes/skills/ quando o Notion está configurado
│   ├── skill-browser.md         ← copiado para ~/.hermes/skills/
│   ├── hermes-backup.service    ← unidade systemd do backup no GitHub (opcional)
│   ├── hermes-backup.timer      ← timer systemd do backup no GitHub (opcional)
│   └── hermes.service           ← unidade systemd (opcional, para iniciar/parar automaticamente)
├── browser/
│   ├── browser_server.py        ← servidor FastAPI + Playwright de busca/fetch
│   ├── requirements.txt
│   └── browser.service          ← modelo de unidade systemd
└── cron/
    ├── README.md                ← como funcionam os agentes agendados
    └── jobs/<nome-do-job>/      ← uma pasta por agente agendado (job.env + prompt.md)
scripts/
├── 01_system_deps.sh            ← Instala pacotes do sistema
├── 02_hermes_init.sh            ← Inicializa o diretório do Hermes
├── 03_browser_setup.sh          ← Configura o serviço de navegador
├── 04_hermes_start.sh           ← Inicia o Docker + auto-início via systemd
├── cron_jobs.sh                 ← Registra cron/jobs/* como tarefas agendadas do Hermes
├── backup_setup.sh              ← Backup no GitHub: chave de deploy, clone, restauração e timer (opcional)
├── backup_sync.sh               ← push/pull/status de memórias, skills e agentes com o repositório
├── 05_security_check.sh         ← Revisão de segurança somente leitura (apenas sugestões)
├── hermes-stop.sh               ← Desligamento gracioso (faz também um backup final, se ativado)
└── lib/
    ├── common.sh                ← funções de log e perguntas usadas por todos os scripts
    └── backup_guard.sh          ← guardrail: bloqueia push em repositório público
```

---

## Acessando o Raspberry Pi via SSH

O SSH permite controlar o Pi a partir do seu computador — sem monitor nem teclado.
Você o usa no modo de instalação remota e no gerenciamento do dia a dia do bot.

### 1  Habilitar o SSH

O jeito mais fácil é durante a gravação, no **Raspberry Pi Imager**: depois de escolher
o SO e o cartão SD, abra a tela de personalização (ícone de engrenagem / "Editar
configurações"), habilite o **SSH** e defina seu usuário e senha.

Se o Pi já estiver rodando, habilite por lá:

```bash
sudo systemctl enable --now ssh
```

### 2  Descobrir o endereço IP do Pi

Com o Pi conectado à sua rede (Ethernet ou Wi-Fi), escolha uma opção:

- No próprio Pi: `hostname -I`
- Do seu computador, via mDNS (funciona de fábrica no Raspberry Pi OS):
  `ping raspberrypi.local` — ou o hostname que você definiu no Imager
- Na página de administração do roteador, na lista de dispositivos conectados.

### 3  Conectar

Do seu computador (Linux, macOS ou Windows PowerShell):

```bash
ssh <usuario>@<endereco-ip>        # ex.: ssh thiago@192.168.1.50
# ou, via mDNS:
ssh <usuario>@raspberrypi.local
```

Na primeira conexão, aceite a impressão digital da chave do host (`yes`) e digite a
senha que você definiu no Imager.

### 4  Opcional: login por chave

Evite digitar a senha a cada conexão:

```bash
ssh-copy-id <usuario>@<endereco-ip>
```

(No Windows, copie o conteúdo de `%USERPROFILE%\.ssh\id_ed25519.pub` para o
`~/.ssh/authorized_keys` do Pi manualmente.) Depois disso, o login por senha pode ser
desabilitado por completo — a etapa de [Revisão de segurança](#revisão-de-segurança)
sugere exatamente como.

---

## Passo a passo da instalação

### 1  Gravar o Raspberry Pi OS (64 bits)

Este projeto usa o **Raspberry Pi OS (64 bits)**. No Raspberry Pi Imager, escolha
*Raspberry Pi OS (other)* → **Raspberry Pi OS Lite (64-bit)** (sem ambiente gráfico) e
habilite o SSH durante a gravação. Confirme após o primeiro boot:

```bash
uname -m                            # deve imprimir aarch64
cat /etc/os-release                 # Raspberry Pi OS / Debian GNU/Linux
```

```bash
# Após o primeiro login, expanda o sistema de arquivos e atualize
sudo raspi-config --expand-rootfs
sudo apt update && sudo apt full-upgrade -y
sudo reboot
```

### 2  Obter o repositório

Clone onde você pretende executar o instalador (no Pi para instalação local, ou no
seu notebook para instalação remota):

```bash
git clone https://github.com/thiagogcosta/hermes-raspberry-pi.git
cd hermes-raspberry-pi
```

### 3  Executar o instalador

```bash
chmod +x install.sh
./install.sh
```

Ele primeiro pergunta onde instalar:

```
Where is Hermes being installed?
  1) This machine is the Raspberry Pi (local)
  2) A remote Pi over SSH (I'll ask for IP/port/user)
```

Em seguida, pergunta tudo o que precisa e escreve o `.env` para você: o token do bot do
Telegram e os IDs de usuários permitidos, o token do Notion (opcional), depois o provedor
de LLM (ele pede a chave da **Anthropic** e a do **OpenRouter**; deixe uma em branco se não for usá-la), para o OpenRouter o id do modelo (veja
[Escolhendo o modelo de LLM](#escolhendo-o-modelo-de-llm)), o token da **NVIDIA** (opcional, para o [fallback](#fallback-para-a-nvidia)) e, por fim, o repositório privado
de [backup no GitHub](#backup-no-github) (opcional).
O canal do Telegram, o Notion, o provedor de LLM e o backup no GitHub são todos **opcionais**: pule e
configure depois de dentro do contêiner (veja abaixo).

O **modo remoto** coleta a mesma configuração no seu notebook, depois copia o
repositório e o `.env` para o Pi via SSH e executa o instalador local lá. Nada fica
escutando conexões de entrada no Pi. Veja [Acessando o Raspberry Pi via
SSH](#acessando-o-raspberry-pi-via-ssh) se você ainda não configurou o SSH.

Por baixo dos panos, a instalação local executa (se o Docker acabou de ser instalado e a sua sessão ainda não
enxerga o grupo `docker`, o instalador roda os passos seguintes com `sg docker` sozinho):

- `scripts/00_preflight.sh`   — verifica Raspberry Pi OS 64 bits (aarch64 + apt), define um limite de memória para a placa
- `scripts/00_configure.sh`   — perguntas interativas, escreve o `.env`
- `scripts/01_system_deps.sh` — Docker, Python, uv, Chromium, Xvfb, git
- `scripts/02_hermes_init.sh` — cria `~/.hermes`, escreve o `config.yaml`
- `scripts/backup_setup.sh` — só se `BACKUP_REPO` estiver definido: cria a chave de deploy, clona o repositório de backup, restaura e ativa o timer
- `scripts/03_browser_setup.sh` — Playwright + Chromium, inicia o serviço de navegador
- `scripts/04_hermes_start.sh` — baixa a imagem, inicia o Hermes, habilita o serviço
  systemd para boot/desligamento
- `scripts/cron_jobs.sh` — registra os agentes de `cron/jobs/` como tarefas agendadas do Hermes
  (nada roda até você habilitar um)
- `scripts/05_security_check.sh` — revisão de segurança somente leitura do Pi; imprime
  os achados e correções sugeridas, não altera nada

### 4  Finalizar a configuração (se você pulou alguma etapa)

Se você pulou o canal do Telegram ou o provedor de LLM, configure-os diretamente dentro
do contêiner em execução e depois reinicie:

```bash
docker exec -it hermes hermes config    # configura provedor / canal
docker exec -it hermes bash             # shell simples como alternativa
docker compose restart hermes
```

Você também pode simplesmente executar `./install.sh` de novo para adicionar os valores ao `.env`.

#### Escolhendo o modelo de LLM

Com o OpenRouter, o modelo é o `OPENROUTER_MODEL` no `.env`. O padrão é
`liquid/lfm-3-1.7b:free`, o modelo de 1,7 bilhão de parâmetros da Liquid AI (contexto de 256K,
feito para agentes e chamada de ferramentas), que não custa nada. Ele roda nos servidores
do OpenRouter, não no Pi. Leia isto antes de mantê-lo:

- A página da variante gratuita no OpenRouter diz que prompts e saídas podem ser retidos
  e usados para treinar modelos da Liquid. O `liquid/lfm-3-1.7b` pago custa cerca de
  US$ 0,08 de entrada / US$ 0,20 de saída por milhão de tokens.
- Um modelo de 1,7B é pequeno para um agente com ferramentas e navegador; se as
  respostas forem fracas, experimente um modelo maior. Qualquer id de
  [openrouter.ai/models](https://openrouter.ai/models) funciona.
- Endpoints gratuitos têm limite de requisições e a disponibilidade varia.

Para trocá-lo em um Pi já instalado, edite `OPENROUTER_MODEL` no `.env` e então:

```bash
./scripts/02_hermes_init.sh        # regenera ~/.hermes/config.yaml (o antigo é mantido como .bak)
docker compose restart hermes
```

#### Fallback para a NVIDIA

Com o `NVIDIA_API_KEY` definido, se o modelo principal falhar (créditos ou tokens esgotados,
limite de requisições, erro de autenticação ou do servidor), o Hermes responde usando
`nvidia/nemotron-3.5-lightning-30b-a3b` na API da NVIDIA. A cada nova mensagem ele tenta o
modelo principal primeiro (se o provedor informar um horário de liberação do limite, ele
espera até lá). Sem o token, nenhum fallback é configurado.

Crie o token (`nvapi-…`) em
[build.nvidia.com](https://build.nvidia.com/nvidia/nemotron-3.5-lightning-30b-a3b) e informe-o
quando o instalador perguntar, ou passe pela linha de comando (fica no histórico do shell):

```bash
./install.sh --nvidia-token nvapi-SEU_TOKEN
```

Em um Pi já instalado, adicione `NVIDIA_API_KEY=nvapi-…` ao `.env` e então:

```bash
./scripts/02_hermes_init.sh        # regenera ~/.hermes/config.yaml
docker compose up -d               # recria o contêiner com a nova variável
```

### 5  Testar

Peça para cada usuário permitido enviar `/start` ao bot. Todos devem receber uma
saudação. Peça ao agente para "pesquisar as notícias de hoje sobre Raspberry Pi" para
verificar se a ferramenta de navegador está funcionando. Se o Notion estiver
configurado, peça para ele "listar minhas páginas do Notion" (veja abaixo).

---

## Configuração do Telegram

1. No Telegram, converse com o [@BotFather](https://t.me/BotFather), envie `/newbot` e copie o
   **token do bot** que ele fornecer.
2. Converse com o [@userinfobot](https://t.me/userinfobot) para obter o **ID numérico** de cada
   pessoa que poderá usar o bot (até duas, separadas por vírgula, sem espaços).
3. Informe ambos ao instalador (`TELEGRAM_BOT_TOKEN` e `TELEGRAM_ALLOWED_USERS` no `.env`),
   ou defina-os depois e execute `./install.sh` de novo, e então `docker compose restart hermes`.

Somente os IDs permitidos recebem respostas; todos os outros são ignorados. Os agentes
agendados entregam ao primeiro usuário permitido por padrão (`DELIVER="telegram"`), ou a
qualquer chat com `telegram:<chat_id>`.

---

## Integração com o Notion

O Hermes conversa com o Notion pelo servidor MCP oficial do Notion (`@notionhq/notion-mcp-server`),
iniciado pelo próprio Hermes a partir do `config.yaml` (`mcp_servers.notion`). Depois de
conectado, você pode conversar no Telegram: "salve isto na minha caixa de entrada do Notion",
"o que vence hoje em Tarefas?", e os agentes agendados podem ler ou escrever no Notion e
enviar o resultado ao Telegram.

1. Crie uma **integração interna** em
   [notion.so/profile/integrations](https://www.notion.so/profile/integrations) e copie o
   token (`ntn_…` ou `secret_…`).
2. No Notion, abra cada página ou banco de dados que o Hermes deve usar → **⋯ → Conexões**
   → adicione sua integração. A integração só enxerga o que for compartilhado com ela.
3. Informe o token ao instalador (ele pergunta na etapa 2/4) ou coloque-o no `.env` e aplique:

```bash
echo 'NOTION_TOKEN=ntn_xxx' >> .env      # ou edite a linha NOTION_TOKEN= vazia existente
./scripts/02_hermes_init.sh              # adiciona o bloco MCP do notion ao ~/.hermes/config.yaml
docker compose up -d --force-recreate hermes
```

4. Teste pelo Telegram: "pesquise no meu Notion por <título da página>". Se as ferramentas
   não aparecerem, envie `/reload-mcp` ao bot e verifique `docker compose logs -f hermes`.

Observações: o servidor MCP é iniciado com `npx`, então o contêiner do Hermes precisa do
Node.js; se os logs disserem que o `npx` está ausente, use uma imagem do Hermes que inclua
o Node ou rode o servidor em outro lugar e aponte `mcp_servers.notion` para a sua `url`. O
token fica armazenado apenas no `.env` e no `~/.hermes/config.yaml`, ambos com modo 600.
Um exemplo pronto, `cron/jobs/example-notion-to-telegram`, envia um resumo matinal das suas
tarefas do Notion para o Telegram.

---

## Agentes agendados (cron)

O Hermes tem um agendador embutido (`hermes cron`) que executa um agente em um horário
definido e envia o resultado ao Telegram. Cada agente é uma pasta em [`cron/jobs/`](cron/README.md):

```
cron/jobs/meu-agente/
├── job.env      ← nome, agenda, destino da entrega, flag ENABLED
└── prompt.md    ← o que o agente deve fazer (autocontido: uma execução do cron não tem memória de chat)
```

Um exemplo (`example-daily-brief`, desabilitado) está incluído. Para adicionar o seu:

```bash
cp -r cron/jobs/example-daily-brief cron/jobs/meu-agente
$EDITOR cron/jobs/meu-agente/job.env cron/jobs/meu-agente/prompt.md    # defina ENABLED=1
./scripts/cron_jobs.sh                                                 # também roda durante o ./install.sh
docker exec -it hermes hermes cron run "<NAME do job.env>"             # dispare uma vez para testar
```

As agendas usam o fuso horário do Pi, a menos que o job defina `TIMEZONE`. Um job também
pode executar um script simples sem LLM (`MODE="script"`), o que é mais barato e confiável
para alertas simples. Os jobs só disparam enquanto o contêiner do Hermes está rodando, o
que acontece após cada boot.

---

## Backup no GitHub

Opcional e **desligado por padrão** (o projeto mantém a memória só no Pi). Quando ativado,
o Hermes faz commit e push periódicos para um repositório **privado** da sua conta:

| Local no Pi          | Pasta no repositório |
|----------------------|----------------------|
| `~/.hermes/memories` | `memories/`          |
| `~/.hermes/skills`   | `skills/`            |
| `cron/jobs`          | `agents/`            |

O banco de sessões (`state.db`) não é copiado. O histórico do Git guarda todas as versões
anteriores, então dá para recuperar uma memória sobrescrita. Atenção: o conteúdo fica nos
servidores do GitHub, em texto simples (não criptografado por você); use um repositório
**privado** e não coloque segredos nas memórias.

1. No GitHub, **crie você mesmo** um repositório **privado e vazio** (por exemplo,
   `hermes-data`). O instalador **nunca cria** o repositório: você o envia.
2. Responda **sim** na etapa 4/4 do instalador. Antes do repositório, ele pede a sua
   **conta do GitHub** (usuário ou organização dona do repositório) e, opcionalmente, um
   **token** ([github.com/settings/tokens](https://github.com/settings/tokens), clássico, escopo
   `repo`; para repositório de organização, a conta precisa de permissão de administração).
   Com o token o instalador:
   - **conecta ao GitHub** e mostra com qual usuário entrou ("Connected to GitHub as …"),
     preenchendo o usuário sozinho se você o deixar em branco;
   - **confirma na hora** que o repositório existe e é privado (recusa um público e avisa, sem
     criar nada, se não o encontrar);
   - depois, no `scripts/backup_setup.sh`, **registra a chave de deploy** com permissão de escrita.

   Em seguida pede o repositório: pode ser só o nome (`hermes-data`, que vira
   `<usuario>/hermes-data`), `owner/repo` ou a URL SSH. Você também pode preencher
   `GITHUB_USER` e `BACKUP_REPO` no `.env` e rodar `./install.sh` de novo.
3. O `scripts/backup_setup.sh` cria uma **chave de deploy SSH** própria (`~/.ssh/hermes_backup`).
   O token é digitado sem eco, entra no `.env` só até esse passo e é **apagado do `.env` logo no
   início do `backup_setup.sh`**, antes de o contêiner subir (no modo remoto, a cópia do seu
   notebook também é apagada). Apague-o em *Settings → Developer settings* depois. Sem token (ou
   respondendo não), **faça à mão**: adicione a chave pública mostrada em *Settings → Deploy
   keys* do seu repositório, marcando **Allow write access**, e pressione Enter. A chave só
   acessa esse repositório. Para rodar sem perguntas, também vale exportar `HERMES_GITHUB_TOKEN`.
4. Ele recusa repositórios **públicos**, clona em `~/.hermes-backup`, restaura um backup
   existente se o Pi ainda não tiver memórias e ativa o `hermes-backup.timer` (de hora em hora) e já faz o primeiro backup.

**Guardrails**

- **Nunca em repositório público.** Todo push (e todo restore) consulta a API do GitHub e é
  **recusado** se o repositório for público, e também se a visibilidade não puder ser
  confirmada (sem internet, limite da API etc.): o bloqueio falha para o lado seguro. Há duas
  camadas: o `backup_sync.sh` e um hook `pre-push` no clone, que barra até um `git push`
  manual dentro de `~/.hermes-backup`. O instalador também recusa ativar o backup.
- **Frequência fixa: de hora em hora.** O backup de `memories/`, `skills/` e `agents/` roda
  **a cada hora cheia** (00:00, 01:00, … 23:00, no fuso horário do Pi; confira com
  `timedatectl`), pelo `hermes-backup.timer` (`OnCalendar=hourly`). Se o Pi estiver desligado
  num desses horários, o backup roda assim que ele ligar. Só há commit quando algo mudou.
- **Outros momentos em que o backup roda:** uma vez no fim da instalação (primeiro backup) e
  uma vez em cada desligamento limpo (`hermes-stop.sh`, limite de 60 s, sem travar o
  desligamento se falhar), além de quando você rodar `./scripts/backup_sync.sh push` à mão.
  Todos passam pelo guardrail acima. Uma queda de energia não executa o backup de desligamento,
  então no pior caso você perde até uma hora de mudanças.

Só há commit quando algo mudou. Nada é apagado do repositório por padrão; use
`BACKUP_SYNC_DELETE=1` para espelhar também as remoções locais. Comandos manuais:

```bash
./scripts/backup_sync.sh push      # Pi -> GitHub
./scripts/backup_sync.sh pull      # GitHub -> Pi (restaurar; sobrescreve arquivos locais diferentes)
./scripts/backup_sync.sh status    # últimos commits do backup
systemctl list-timers hermes-backup.timer
```

Para restaurar em um Pi novo, informe o mesmo repositório no instalador e adicione a nova
chave de deploy: se não houver memórias locais, o backup é baixado antes de o Hermes iniciar.

---

## Revisão de segurança

A última etapa da instalação (`scripts/05_security_check.sh`) executa uma revisão rápida
e somente leitura do Pi e imprime tudo o que vale a pena reforçar. Ela nunca altera o
sistema: cada achado vem com o comando para corrigi-lo, e você decide o que aplicar.
Nenhuma das correções é necessária para o Hermes funcionar.

Ela verifica:

- `.env` legível por outros usuários locais (ele guarda suas chaves de API)
- a conta padrão `pi` ainda existir (alvo comum de força bruta)
- autenticação por senha no SSH ou login direto como root habilitados
- ausência do fail2ban (bane IPs após repetidas falhas de login SSH)
- nenhum firewall de host ativo (o Hermes não precisa de portas de entrada, então você pode fechar tudo)
- atualizações automáticas de segurança não instaladas
- atualizações de pacotes pendentes

Execute de novo quando quiser:

```bash
./scripts/05_security_check.sh
```

---

## Memória e desligamento

A memória e as skills ficam no Pi, em `~/.hermes` (memórias, skills, banco de dados de
sessões). Por padrão nada é enviado para fora do dispositivo; só o [backup no
GitHub](#backup-no-github), se você ativá-lo, copia memórias, skills e agentes para o seu repositório privado.

```bash
# Desligamento gracioso (recomendado)
./scripts/hermes-stop.sh

# Ou pare o contêiner diretamente
docker compose stop hermes
```

---

## Atualizando o Hermes

```bash
docker compose pull
docker compose up -d
```

---

## Resiliência a reinicializações e quedas de energia

O instalador configura isso automaticamente, então não há nada extra a fazer:

- `hermes-browser.service` e `hermes.service` estão ambos habilitados, então o Hermes e o
  servidor de navegador iniciam no boot.
- O contêiner Docker usa `restart: unless-stopped`, então se recupera sozinho se travar.
- Em um desligamento ou reinicialização limpa, o `hermes.service` executa
  `scripts/hermes-stop.sh`, que para o contêiner de forma graciosa.

Verifique depois de reiniciar:

```bash
systemctl is-enabled hermes.service hermes-browser.service
```

## Logs

```bash
docker compose logs -f hermes             # Gateway do Hermes
journalctl -u hermes-browser -f           # Servidor de navegador
docker exec -it hermes hermes cron list   # agentes agendados e o status da última execução
```

---

## Versionamento

A versão do projeto é gerenciada com o [bumpversion](https://github.com/c4urself/bump2version)
(`.bumpversion.cfg`) e a versão atual aparece no topo deste README (linha e badge). Não
edite a versão manualmente: use os atalhos do `Makefile`.

```bash
pip install bump2version   # uma vez

make bump_patch            # 0.1.0 -> 0.1.1  (correções)
make bump_minor            # 0.1.0 -> 0.2.0  (novas funcionalidades)
make bump_major            # 0.1.0 -> 1.0.0  (mudanças incompatíveis)
```

Cada comando atualiza `.bumpversion.cfg`, o `pyproject.toml` e este README, cria o commit
`[release] bump version: X → Y` e a tag `vX.Y.Z`. A árvore git precisa estar limpa
(sem alterações pendentes). Para só simular: `bumpversion --dry-run --verbose patch`.

---

## Licença

**Código: MIT.** Todos os scripts, modelos e o servidor de navegador deste repositório
estão sob a [Licença MIT](LICENSE): use, modifique e redistribua livremente, inclusive
para fins comerciais.

Este projeto é baseado no [hermes-pi](https://github.com/PapaDanielVi/hermes-pi) de
PapaDanielVi, também licenciado sob MIT.

---

## Como citar

> Thiago Costa. *hermes-raspberry-pi: Hermes Agent auto-hospedado em Raspberry Pi 3B+*.
> Disponível em <https://github.com/thiagogcosta/hermes-raspberry-pi>. Licença MIT.

```bibtex
@misc{hermes-raspberry-pi,
  author       = {Costa, Thiago},
  title        = {hermes-raspberry-pi: self-hosted Hermes Agent on Raspberry Pi 3B+},
  year         = {2026},
  howpublished = {\url{https://github.com/thiagogcosta/hermes-raspberry-pi}},
  note         = {MIT License. Based on hermes-pi by PapaDanielVi.}
}
```

---

## Desenvolvimento e qualidade

O projeto usa **Poetry** (dependências e `pyproject.toml`), **Ruff** (lint e formatação) e
**pre-commit** (roda tudo antes de cada commit). Isso vale só para quem mexe no código; para
apenas instalar o Hermes no Pi nada disso é necessário (o servidor de navegador usa o
`browser/requirements.txt`, mantido em sincronia com o `pyproject.toml`).

```bash
make lock         # gera o poetry.lock (Poetry 1.8.3)
make quality      # instala o pre-commit (3.8.0) e roda ruff, ruff-format e checks em todos os arquivos
make tests        # pytest com cobertura (mínimo de 70%)
make local-start  # sobe o servidor de navegador na sua máquina (porta 5555)
make start | end | clear | logs   # atalhos do docker compose do Hermes
make help         # lista todos os alvos
```

- **Ruff** (`[tool.ruff]` no `pyproject.toml`): linha de 88 colunas, aspas simples e as regras
  C, F, E, W, B e I (mccabe, pyflakes, pycodestyle, bugbear e isort).
- **pre-commit** (`.pre-commit-config.yaml`): `check-toml`, `check-yaml`, `end-of-file-fixer`,
  `trailing-whitespace`, `ruff --fix` e `ruff-format`. Se um hook alterar arquivos, o commit é
  interrompido: revise com `git diff`, adicione de novo e faça o commit outra vez.
- **Testes** (`tests/`): cobrem o servidor de navegador (`browser/browser_server.py`) com um
  Chromium falso, sem rede.
- **Versão:** fica em `.bumpversion.cfg`, `pyproject.toml` e neste README; use sempre
  `make bump_patch|minor|major` (veja [Versionamento](#versionamento)).

---

## Contribuindo

Sugestões, relatos de bugs e melhorias são bem-vindos.

- **Encontrou um bug?** Abra uma [issue](https://github.com/thiagogcosta/hermes-raspberry-pi/issues)
  descrevendo sua placa, a versão do SO e a etapa da instalação que falhou.
- **Quer melhorar o instalador ou a documentação?** Faça um fork do repositório, faça sua
  alteração e abra um [pull request](https://github.com/thiagogcosta/hermes-raspberry-pi/pulls).
- **Testou em outra placa?** Avise em uma issue para que as notas de hardware possam ser
  atualizadas.

---

## Contribuidores <sup>2</sup>

<p>
  <a href="https://github.com/thiagogcosta"><img src="docs/contributors/thiagogcosta.svg" width="32" height="32" alt="@thiagogcosta" align="middle"></a>
  <a href="https://github.com/thiagogcosta"><b>thiagogcosta</b></a> Thiago Costa
</p>

<p>
  <a href="https://github.com/claude"><img src="docs/contributors/claude.svg" width="32" height="32" alt="@claude" align="middle"></a>
  <a href="https://github.com/claude"><b>claude</b></a> Claude
</p>
