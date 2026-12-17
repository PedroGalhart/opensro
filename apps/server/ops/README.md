# ops: colocar o OpenSRO no ar (fork PedroGalhart/opensro)

Os mantenedores do OpenSRO guardam a árvore `ops/` em um repositório privado
(`internal/testsupport/opstree`). Esta é uma árvore própria do fork, escrita
a partir do código que a consome:

| Arquivo | Para que serve | Quem lê |
| --- | --- | --- |
| `nomad/jobs/agent.nomad.hcl` | Job do Agent (contas, login, diretório de shards) | `sro-nomad deploy` (`jobinputs.go`) |
| `nomad/jobs/gameworld.nomad.hcl` | Um job por shard habilitado | `sro-nomad deploy`, `shardsettings_test.go` |
| `nomad/config/dev-windows.hcl` | Nomad de desenvolvimento (`sro-nomad dev-agent`) | `dev_agent.go`, `deploy_credential.go` |
| `nomad/config/server-linux-production.hcl.example` | **Produção em um único servidor Linux** | você |
| `nomad/config/client-windows-*.hcl.example` | Clientes Windows de um cluster maior | `deployment_test.go` |
| `nomad/acl/sro-deployer.policy.hcl` | Política do token de deploy | `deploy_credential.go` |
| `systemd/nomad.service` | Nomad como serviço, sem root | você |
| `nginx/opensro.conf.example` | HTTPS, site, `/api/` e `/shards/<id>/transport/` | você |

Para desenvolvimento local, `pnpm local` continua sendo o caminho mais simples e
não usa nada disto.

> **Estado:** escrito sem poder compilar nem rodar Nomad (sem rede para Go e Nomad
> no ambiente onde foi feito). O primeiro deploy é o teste. Rode
> `go test ./cmd/operations/sro-nomad/ ./internal/config/shardsettings/` antes:
> com `ops/` presente, os testes que comparam o código com os jobs deixam de ser
> pulados e conferem estes arquivos.

---

## Arquitetura (um servidor)

```text
Internet ──443──► nginx ──┬─ /play, /assets, /hd ─► /var/www/opensro/client (site estático)
                          ├─ /api/ ───────────────► 127.0.0.1:8787  Agent      ┐
                          └─ /shards/<id>/transport/► 127.0.0.1:8788  GameWorld ├─ Nomad (raw_exec,
                                                    127.0.0.1:8791  controle   ┘   usuário opensro)
```

Tudo roda em loopback (`-host-network loopback`); só o nginx fica exposto.
WebTransport não passa por proxy TCP, então os jogadores usam o WebSocket.

## 1. Máquina de build (Windows)

Precisa do cliente v1.150 (ver `docs/guides/GETTING_STARTED.md`).

```powershell
corepack pnpm install --frozen-lockfile
corepack pnpm assets build full
corepack pnpm task build server-game-data
corepack pnpm --filter @sro/client-next build:release
```

Resultados a copiar para o servidor:

- dados do servidor: `apps/server/.generated/game-data/` (pasta inteira);
- pacote do cliente: `apps/client-next/temp/artifacts/beta/<data>/` (o mais novo).

## 2. Servidor Linux (Ubuntu/Debian x64)

Recomendado para começar: 4 vCPU, 8 GB RAM, SSD. Abrir só 22, 80 e 443.

```sh
apt install -y nginx certbot python3-certbot-nginx git unzip
# Go: a versão do apps/server/go.mod (https://go.dev/dl/)
# Nomad: a versão que dev_agent.go fixa (developmentNomadVersion, hoje 2.0.7)

useradd --system --create-home --home-dir /srv/opensro --shell /bin/bash opensro
install -d -o opensro -g opensro /var/lib/opensro/nomad /var/www/opensro
sudo -u opensro git clone https://github.com/PedroGalhart/opensro /srv/opensro/opensro
```

Copie os dados do servidor para `/srv/opensro/opensro/apps/server/.generated/game-data/`
e o pacote do cliente para `/srv/opensro/client-package/`.

## 3. Nomad

```sh
install -d /etc/nomad.d
cp apps/server/ops/nomad/config/server-linux-production.hcl.example /etc/nomad.d/nomad.hcl
cp apps/server/ops/systemd/nomad.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now nomad

export NOMAD_ADDR=http://127.0.0.1:4646
nomad acl bootstrap            # guarde o Secret ID (token de gerência) fora do servidor
export NOMAD_TOKEN=<secret-id-de-gerencia>
nomad namespace apply -description "OpenSRO" sro
nomad acl policy apply -description "sro-nomad deploy" sro-deployer apps/server/ops/nomad/acl/sro-deployer.policy.hcl
```

Nomad rodando sem root: confira em `nomad node status -self -verbose` que o driver
`raw_exec` aparece como saudável. Se não aparecer, veja o log (`journalctl -u nomad`).

## 4. Segredos e mundo (como usuário opensro, em `apps/server`)

```sh
sudo -iu opensro && cd /srv/opensro/opensro/apps/server

go run ./cmd/operations/sro-provision-identity -state-dir .state/cluster   # chaves de sessão e token
go run ./cmd/operations/hash-agent-password                                # gera o hash da senha
```

Crie `.state/cluster/accounts.json` (modo 600) com as contas iniciais:

```json
[{"id": "admin", "passwordHash": "<hash gerado acima>"}]
```

O catálogo é dividido em pedaços de 48 KiB no deploy. Até esse tamanho (centenas de
contas) ele chega intacto; acima disso, confira o arquivo renderizado em
`secrets/accounts.json` da alocação, porque cada pedaço termina em uma quebra de linha.

GMs (vazio = nenhum): `.state/cluster/gm-characters.txt`, no formato `global-official:NomeDoPersonagem`.

Banco de cada shard habilitado em `config/shards.json`:

```sh
go run ./cmd/operations/sro-init -shard global-official
```

## 5. Deploy

Um token de deploy curto, só com a política `sro-deployer` (o `sro-nomad` recusa outros):

```sh
export NOMAD_ADDR=http://127.0.0.1:4646
export NOMAD_TOKEN=$(nomad acl token create -name deploy -type client -policy sro-deployer -ttl 1h -json | jq -r .SecretID)

go run ./cmd/operations/sro-nomad deploy -build \
  -namespace sro \
  -host-network loopback \
  -identity-issuer http://127.0.0.1:4646 \
  -allowed-origins https://game.example.com

go run ./cmd/operations/sro-nomad status
```

Na primeira subida, o GameWorld povoa o mundo e pode levar alguns minutos.

## 6. Site e HTTPS

```sh
go run ./cmd/operations/sro-nomad publish-client -package /srv/opensro/client-package -web-root /var/www/opensro
certbot certonly --nginx -d game.example.com
cp apps/server/ops/nginx/opensro.conf.example /etc/nginx/sites-available/opensro.conf   # trocar o domínio
ln -s ../sites-available/opensro.conf /etc/nginx/sites-enabled/ && nginx -t && systemctl reload nginx
```

Abra `https://game.example.com/play`.

## Operação

- Atualizar: `git pull` no fork, novo build dos dados/cliente quando mudarem, e repetir o passo 5 (e 6).
- Aviso aos jogadores: `sro-nomad notice`; manutenção: `sro-nomad maintenance-list`.
- Parar: `sro-nomad stop`. Trocar a chave de sessão: `sro-nomad rotate-session-key`.
- Backup diário, fora do servidor: `.state/` inteiro (bancos SQLite dos shards e do Agent, chaves).
- Licença: o fork é público (AGPL) e mantém o "Powered by OpenSRO".

## Diferenças conhecidas em relação à árvore privada

- `SRO_AGENT_URL` do GameWorld vem da variável `agent_url` deste fork (padrão
  `http://127.0.0.1:8787`), porque o `sro-nomad` não a repassa ao job.
- O diretório de trabalho é a raiz do módulo (`module_root`, ou derivado de `catalog_path`),
  porque alguns arquivos de `config/` são lidos por caminho relativo.
- `task_user` é declarado mas não usado: aqui o Nomad inteiro roda como `opensro`.
