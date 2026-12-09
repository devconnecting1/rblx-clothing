# Publicar no Roblox pelo GitHub (sem PC)

Este guia deixa o GitHub construir o lugar (`place.project.json` com Rojo),
enviá-lo ao Roblox pela **Open Cloud API** oficial e testá-lo nos servidores do
Roblox. Tudo pode ser feito pelo celular (navegador). Os workflows são:

| Workflow | Arquivo | O que faz |
| --- | --- | --- |
| **Publish to Roblox** | `.github/workflows/publish.yml` | Constrói, envia como **Saved** (não vai ao ar) ou **Published** (vai ao ar) e, se você quiser, roda os testes na nuvem antes de publicar. |
| **Cloud tests** | `.github/workflows/cloud-tests.yml` | Constrói, envia como **Saved** e roda os testes na nuvem. Roda também toda segunda-feira. Nunca publica. |

Resumo do caminho: **(0)** ter a experiência criada → **(1)** achar Universe ID
e Place ID → **(2)** criar a chave de API → **(3)** guardar chave e IDs no
GitHub → **(4)** rodar o workflow.

---

## 0. A experiência precisa existir antes

A Open Cloud **atualiza um lugar que já existe**; ela não cria experiências.
Na documentação oficial que consultei, a criação de uma experiência nova só
aparece pelo Roblox Studio (**File > Publish**, em
`content/en-us/production/publishing/publish-games-and-places.md`). Não há
endpoint documentado para criar uma experiência, e não encontrei na
documentação um fluxo de "criar experiência" só pela web (se o seu Creator Hub
tiver um botão para isso, ele serve, mas não consegui confirmar na documentação).

O que fazer, uma única vez:

1. Em qualquer computador com Roblox Studio (o seu, de um amigo, uma lan house
   ou um PC na nuvem), abra `dist/AtelierCatalog.rbxl`
   (ou baixe o artefato `place` de uma execução do workflow).
2. **File > Publish** e crie a experiência com o nome que quiser.
3. Pronto: a partir daqui o celular basta. Todas as atualizações seguintes vão
   pelo GitHub.

Observação do mesmo arquivo da documentação: uma experiência recém-publicada
fica **privada** (só você e quem tem acesso de edição). Tornar pública é outro
passo, feito no Creator Dashboard (veja a seção 9).

---

## 1. Achar o Universe ID e o Place ID

1. Abra <https://create.roblox.com/dashboard/creations> no navegador do celular
   (se a tela ficar apertada, use **Versão para computador** / **Desktop site**
   no menu do navegador).
2. Toque na experiência e depois na aba **Places** (menu da esquerda).
3. Toque no lugar (o *start place*). A URL fica assim:

   `https://create.roblox.com/dashboard/creations/experiences/`**`1234567890`**`/places/`**`9876543210`**`/configure`

   - número depois de `/experiences/` = **Universe ID** (o ID da experiência);
   - número depois de `/places/` = **Place ID** (o ID do lugar).

Fonte: `content/en-us/cloud/guides/usage-place-publishing.md` (passo "Get the
Place ID") e `content/en-us/cloud/auth/api-keys.md` ("use its universe ID, not
a place ID").

---

## 2. Criar a chave de API (API key)

1. Abra <https://create.roblox.com/dashboard/credentials?activeTab=ApiKeysTab>
   e toque em **Create API Key**.
2. **Name**: por exemplo `GITHUB_PUBLISH`.
3. **Access Permissions**: adicione estes três sistemas, **cada um restrito a
   esta experiência** (opção *Restrict by Experience* / selecionar a experiência):

| API system (nome na tela) | Operações | Scope | Para que serve |
| --- | --- | --- | --- |
| `universe-places` | **write** | `universe-places:write` | Enviar a versão do lugar (endpoint principal, Saved e Published). |
| `universe` | **publish** | `universe:publish` | Necessária para publicar quando se usa o endpoint alternativo `assets` (a documentação atual a exige para publicar). Mantenha por segurança contra mudança de regra. |
| `universe.place.luau-execution-session` | **read** e **write** | `universe.place.luau-execution-session:read` e `:write` | Rodar os testes Luau nos servidores do Roblox. Só é preciso se for usar os testes na nuvem. |

   O nome exato do sistema na lista da tela pode ser um pouco diferente do
   scope; se tiver dúvida, procure pelo texto do scope.

   Atalho opcional (formato documentado em `api-keys.md`, "Build prefill links";
   o formulário avisa e ignora qualquer permissão que não reconhecer, então
   confira a tabela acima antes de salvar):

   `https://create.roblox.com/dashboard/credentials?prefill=1&scope=universe-places%3A%3Awrite&scope=universe%3A%3Apublish&scope=universe.place.luau-execution-session%3A%3Aread%2Cwrite`

4. **Crie a chave com a sua conta de usuário, não com um grupo.** A
   documentação avisa que chaves de grupo não podem receber a permissão de
   publicar (`usage-place-publishing.md`).
5. **Security**: veja a seção 2.1 abaixo.
6. **Expiration** (opcional): se definir, anote para renovar. Sem validade
   definida, a chave ainda **expira sozinha após 60 dias sem uso**
   (`api-keys.md`, "API key status"). O workflow semanal *Cloud tests* usa a
   chave toda semana e evita isso.
7. Toque em **Save & Generate key** e **copie a chave na hora**: ela só aparece
   uma vez. Cole-a direto no GitHub (seção 3). Nunca coloque a chave no
   código, em issue, em mensagem ou em print.

### 2.1 Restrição de IP

O formulário permite limitar a chave a certos IPs (notação CIDR). **Os
workflows rodam em máquinas do GitHub, cujos IPs variam e não são fixos.** Por
isso:

- Recomendado para este caso: **deixe a restrição de IP desligada** (a própria
  documentação diz que, sem IP fixo, pode-se deixar *Restrict IP addresses*
  desmarcado). Se o formulário exigir um valor, o equivalente é `0.0.0.0/0`
  (qualquer IP).
- A troca (tradeoff): qualquer pessoa que roubar a chave poderia usá-la de
  qualquer lugar. Por isso, reduza o estrago: escopos mínimos (tabela acima),
  **restrita a uma experiência**, guardada só em **GitHub Secret**, publicação
  ao vivo protegida por aprovação (seção 4) e, se quiser, validade curta.
- Se um dia hospedar o runner em IP fixo (self-hosted), aí sim vale restringir.

---

## 3. Guardar chave e IDs no GitHub (pelo celular)

Use o **navegador** (Chrome/Safari). A tela de *Settings > Secrets* do
repositório normalmente não existe no app do GitHub; se o navegador mostrar
uma versão apertada, ative **Versão para computador**.

1. Abra o repositório no GitHub > **Settings**.
2. **Secrets and variables > Actions**.
3. Aba **Secrets** > **New repository secret**:
   - Name: `ROBLOX_API_KEY`
   - Secret: cole a chave > **Add secret**.
4. Aba **Variables** > **New repository variable** (duas vezes):
   - `ROBLOX_UNIVERSE_ID` = o Universe ID da seção 1;
   - `ROBLOX_PLACE_ID` = o Place ID da seção 1.

> **Nomes alternativos aceitos:** os workflows também aceitam o secret `ROBLOX_CLOUD_API` (chave) e os IDs como *secrets* `ROBLOX_UNIVERSE_ID` e `ROBLOX_LOCAL_ID` (Place ID — "ID do local" na interface em português).

Se algum desses três não estiver configurado, os workflows **não falham**:
constroem o lugar, mostram um aviso ("Roblox step skipped / Not configured
yet") e **não enviam nada**.

---

## 4. Proteger a publicação ao vivo (recomendado)

Os envios **Published** usam o *Environment* `roblox-production`. O GitHub o
cria sozinho na primeira execução, mas sem proteção. Para exigir sua aprovação:

1. Repositório > **Settings > Environments > New environment** > nome
   `roblox-production` (ou abra-o se já existir).
2. Marque **Required reviewers**, adicione você mesmo e salve.

Daí em diante, todo envio Published fica **"Waiting"** até você abrir a
execução (também chega notificação no app do GitHub) e tocar em **Review
deployments > Approve**. Os envios *Saved* não pedem aprovação.

Opcional: em vez de Secret/Variables do repositório, você pode criar os mesmos
nomes dentro do Environment.

---

## 5. Rodar os workflows

Pelo site (ou pelo app do GitHub, se ele mostrar o botão):

1. Repositório > **Actions**.
2. Toque em **Publish to Roblox** > **Run workflow**.
3. Escolha:
   - **version_type**: `Saved` (não vai ao ar; use para testar) ou `Published` (vai ao ar);
   - **run_cloud_tests**: ligado (padrão) para rodar os testes na nuvem;
   - **publish_api**: deixe `versions` (veja a seção 7).
4. **Run workflow** e abra a execução. A página **Summary** mostra o número da
   versão enviada e o resultado dos testes. O arquivo construído fica em
   **Artifacts > place** (um `.rbxl` que você pode abrir no Studio depois).

Para só testar (sem tocar no que está ao vivo): **Actions > Cloud tests > Run
workflow**.

Fluxo com `Published` e testes ligados: o workflow envia primeiro como **Saved**,
roda os testes nessa versão e **só publica se todos passarem**. Se algo
falhar, nada vai ao ar.

Publicar por tag: enviar uma tag `v*` (por exemplo `v1.0.0`) também dispara
`Publish to Roblox` como **Published**. Se não quiser isso, apague o bloco
`push: tags` de `publish.yml`.

---

## 6. Saved x Published

Definição oficial do parâmetro `versionType`
(`content/en-us/reference/cloud/universes-api/v1.json`):

- **Saved**: o arquivo do lugar é **salvo** como nova versão, **mas não
  publicado**. É o equivalente a *Save to Roblox* no Studio. Não muda o que os
  jogadores recebem.
- **Published**: o arquivo é salvo **e publicado**. É o equivalente a *Publish
  to Roblox*: novos servidores passam a usar essa versão.

Detalhes úteis (`content/en-us/projects/update-games.md`): jogadores que já
estão em servidores antigos **não são removidos** na hora; esses servidores
são trocados quando esvaziam. Para forçar a troca: Creator Dashboard >
**Configurations > Server management > Restart Servers** (com *Restart only
servers with outdated versions*). A Open Cloud também tem o endpoint
`POST /cloud/v2/universes/{universeId}:restartServers` (scope `universe:write`),
que **não** é usado por estes workflows.

Publicar uma versão não torna a experiência pública: o público-alvo e a
liberação são configurados à parte (seção 9).

---

## 7. O que os scripts chamam (endpoints verificados)

Todos usam `https://apis.roblox.com` e o cabeçalho `x-api-key`. A chave nunca é
impressa nos logs.

| Script | Endpoint | Scope | Fonte (repositório `Roblox/creator-docs`) |
| --- | --- | --- | --- |
| `publish-place.mjs` (padrão `versions`) | `POST /universes/v1/{universeId}/places/{placeId}/versions?versionType=Saved\|Published`, corpo = arquivo (`application/octet-stream` para `.rbxl`, `application/xml` para `.rbxlx`). Resposta: `{"versionNumber": N}`. | `universe-places:write` | `content/en-us/reference/cloud/universes-api/v1.json` e `openapi.json` (`Places_CreatePlaceVersionApiKey`) |
| `publish-place.mjs --api assets` | `PATCH /assets/v1/assets/{placeId}` (multipart: `request` = `{"assetId":…,"assetType":"Place","published":true\|false}` e `fileContent`) e depois `GET /assets/v1/operations/{operationId}` até `done`. | Saved: `universe-places:write`; Published: `universe:publish` | `content/en-us/cloud/guides/usage-place-publishing.md` e `openapi.json` (`Assets_UpdateAsset`, `Assets_GetOperation`) |
| `run-luau.mjs` | `POST /cloud/v2/universes/{u}/places/{p}/versions/{v}/luau-execution-session-tasks` com `{"script": "...", "timeout": "120s"}` | `universe.place.luau-execution-session:write` | `openapi.json` (`Cloud_CreateLuauExecutionSessionTask__Using_Universes_Places`) |
| `run-luau.mjs` | `GET /cloud/v2/{task.path}` (consulta até `COMPLETE`/`FAILED`/`CANCELLED`) | `…luau-execution-session:read` ou `:write` | `openapi.json` (`Cloud_GetLuauExecutionSessionTask`) |
| `run-luau.mjs` | `GET /cloud/v2/{task.path}/logs?view=STRUCTURED` | `…:read` ou `:write` | `openapi.json` (`Cloud_ListLuauExecutionSessionTaskLogs`) |

Por que dois endpoints de envio? A página de uso mais recente
(`usage-place-publishing.md`) descreve o endpoint `assets` (assíncrono, com
operação para consultar), enquanto a referência "Place publishing"
(`universes-api/v1.json`) continua documentando o endpoint `versions`
(síncrono, devolve o número da versão e é o que os workflows usam por padrão).
Se um dia o padrão parar de funcionar, rode o workflow com
`publish_api = assets`.

Chaves e permissões (escopos): `content/en-us/cloud/auth/api-keys.md` e
`content/en-us/cloud/reference/scopes.md`. Formato de erros:
`content/en-us/cloud/reference/errors.md`.

---

## 8. Os testes na nuvem

`tools/opencloud/run-luau.mjs` usa a **Luau Execution API** para executar um
script Luau, nos servidores do Roblox, dentro da versão do lugar que acabou de
ser enviada. Dois scripts rodam:

1. `tools/opencloud/tests/cloud-smoke.luau` (motor real, sem jogadores):
   - confere o layout (`ReplicatedStorage.Shared`, `ServerScriptService.CatalogServer`, cliente);
   - faz `require` de todos os ModuleScripts do projeto;
   - confere que os Enums usados existem (`CatalogSortType`, `AvatarAssetType`, `BundleType`, `MarketplaceProductType` etc.);
   - monta `CatalogSearchParams` como o `CatalogService` faz, para todas as categorias e ordenações;
   - monta `HumanoidDescription` e chama `Players:CreateHumanoidModelFromDescriptionAsync` em R15 e R6;
   - tenta uma busca real com `AvatarEditorService:SearchCatalogAsync` (**só informa**: se o serviço não for permitido nesse contexto, aparece `SKIP`, não falha).
2. `tests/run.luau` (os testes puros), com os `require("../src/...")`
   reescritos para instâncias do lugar (`--rewrite-repo-requires`), de modo
   que os mesmos testes rodam dentro do motor.

Como ler o resultado: cada verificação imprime `PASS`, `FAIL` ou `SKIP` e o
final traz `SUMMARY` e `RESULT: PASS|FAIL`. Se algo falhar, o script chama
`error()`, a tarefa fica `FAILED` e o workflow fica vermelho. `SKIP` significa
"não suportado neste contexto" (por exemplo, a busca de catálogo, ou
`CreateHumanoidModelFromDescriptionAsync` quando o Roblox bloqueia a chamada
nesse ambiente); não é falha do projeto.

O que a documentação diz sobre o ambiente de execução
(`openapi.json`, descrição de `LuauExecutionSessionTask`): **a física não
roda e os Scripts/LocalScripts do lugar não iniciam sozinhos**; os
ModuleScripts podem ser requeridos; mudanças no DataModel ficam só na tarefa e
não são salvas; chamadas a serviços de nuvem (como DataStores) **são
possíveis**, por isso os testes nunca escrevem nada.

---

## 9. Configurações que continuam manuais

Nem tudo é automatizável pela Open Cloud. Verifiquei os campos do recurso
*Universe* (`openapi.json`, schema `Universe`): ele só expõe, por exemplo,
plataformas habilitadas, voz, preço de servidor privado e links sociais.
**Não há campo para "Allow Third Party Sales" nem para "Enable Studio Access
to API Services".**

| Configuração | Quando importa | Como fazer sem PC |
| --- | --- | --- |
| **Allow Third Party Sales** | **Obrigatória** para vender itens de outros criadores (`marketplace/homestore.md`: *Experience Settings > Security*). | A documentação só descreve o caminho **Studio > File > Experience Settings > Security**. Não encontrei na documentação um equivalente na web. Veja a nota abaixo sobre a propriedade `Workspace.AllowThirdPartySales`. |
| **Enable Studio Access to API Services** | Só serve para testar DataStore **dentro do Studio** (`cloud-services/data-stores/index.md`). Não afeta servidores publicados. | Não é necessária se você nunca abre o Studio. |
| **Tornar a experiência pública / público-alvo** | Para outras pessoas jogarem (`production/publishing/publish-games-and-places.md`). | Creator Dashboard > sua experiência > **Publish settings > Manage Audience > Manage access** (web). O questionário de classificação etária é descrito pelo Studio (*File > Publish*); pode ser preciso um computador uma vez. |
| **Restart de servidores** após publicar | Faz jogadores migrarem para a versão nova. | Creator Dashboard > **Configurations > Server management > Restart Servers** (web). |

**Nota sobre Allow Third Party Sales.** `Workspace.AllowThirdPartySales` é uma
propriedade do `Workspace` (`content/en-us/reference/engine/classes/Workspace.yaml`:
*"Determines whether assets created by other users can be sold in the game"*,
`can_save: true`), ou seja, é **gravada dentro do arquivo do lugar**. Como o
Rojo consegue gerá-la (testei com `rojo build`: sai `<bool
name="AllowThirdPartySales">true</bool>`), é possível declará-la no
`place.project.json` em `Workspace > $properties > AllowThirdPartySales: true`
e enviá-la pelo workflow. **Não consegui confirmar na documentação** que o
envio pela Open Cloud aplique essa propriedade à configuração da experiência
(o painel *Experience Settings* é a fonte oficial). Se o catálogo mostrar os
itens mas as compras de terceiros forem recusadas, é esse o primeiro ponto a
verificar. (Sugestão ainda não aplicada ao projeto.)

---

## 10. Limites (da documentação)

| Limite | Valor | Fonte |
| --- | --- | --- |
| Publicar lugar (`versions`) | 30 requisições por minuto por dono da chave | `openapi.json` (`x-roblox-rate-limits`) |
| Tamanho do arquivo no endpoint `versions` | 10 MiB (10 485 760 bytes). O script recusa antes de enviar e sugere `--api assets`. | `universes-api/v1.json` (`x-roblox-size-limit`) |
| Tamanho máximo de um lugar | 100 MB (limite geral do Roblox) | `content/en-us/includes/place-size-limit.md` |
| Atualizar asset (`assets`) / consultar operação | 120 / 300 requisições por minuto | `openapi.json` |
| Criar tarefa Luau | **5 por minuto** por dono da chave; no máximo **10 tarefas incompletas por lugar** (senão HTTP 429) | `openapi.json` |
| Consultar tarefa / logs | 200 / 45 por minuto | `openapi.json` |
| Script Luau | até 4 MB; tempo padrão 5 min (os workflows pedem 120 s); retorno JSON até 4 MB | `openapi.json` |
| Logs da tarefa | até 450 KB retidos; tarefas guardadas por 24 h | `openapi.json` |
| Chave sem uso | expira em 60 dias | `api-keys.md` |
| HTTP 429 | usar `retry-after`; os scripts já esperam e tentam de novo (até 3 vezes) | `rate-limits.md` |
| Tipos que a API de publicação **não** atualiza | `EditableImage`, `EditableMesh`, `PartOperation`, `SurfaceAppearance`, `BaseWrap` (este projeto não os usa) | `usage-place-publishing.md` |

Se você pedir mais de 5 execuções Luau por minuto, o Roblox responde 429. Os
workflows usam só 2 por execução.

---

## 11. Problemas comuns

| Mensagem | Causa provável | O que fazer |
| --- | --- | --- |
| `Roblox step skipped / Not configured yet` | Falta o Secret ou uma Variable. | Seção 3. |
| `HTTP 401 API key not valid...` | Chave errada, desativada, expirada, sem o scope ou restrita por IP. | Confira a seção 2; abra a chave e veja *Status*; gere outra e atualize o Secret. |
| `HTTP 403 Publish not allowed on this place` | O dono da chave não tem permissão de edição na experiência, ou a chave é de grupo. | Use chave da sua conta de usuário (dona ou com acesso de edição). |
| `HTTP 404 ... does not exist` | Universe ID ou Place ID errados. | Refaça a seção 1. |
| `HTTP 409 ... does not belong` | O Place ID não pertence ao Universe ID. | Use os dois da mesma experiência. |
| `HTTP 429` | Muitas requisições por minuto. | Espere um minuto e rode de novo. |
| Teste: `HTTP 404 ... Check ... place VERSION` | A versão recém-enviada ainda não ficou visível. | O script já tenta de novo 4 vezes; se persistir, rode `Cloud tests` outra vez. |
| Teste: `FAIL ...` | Problema real no projeto. | Abra o **Summary** da execução e leia a linha `FAIL`. |

---

## 12. Arquivos desta parte

- `tools/opencloud/publish-place.mjs` — envia o `.rbxl`.
- `tools/opencloud/run-luau.mjs` — roda Luau nos servidores do Roblox e espera o resultado.
- `tools/opencloud/tests/cloud-smoke.luau` — verificações no motor real.
- `tools/opencloud/ci-run.sh` e `install-rojo.sh` — ajudantes usados pelos workflows.
- `tools/opencloud/selftest.mjs` — teste offline dos scripts (`node tools/opencloud/selftest.mjs`; sem rede e sem chave).
- `.github/workflows/publish.yml` e `.github/workflows/cloud-tests.yml`.

Para rodar localmente em um computador (opcional):

```bash
export ROBLOX_API_KEY=...            # nunca faça commit disto
export ROBLOX_UNIVERSE_ID=1234567890
export ROBLOX_PLACE_ID=9876543210
rojo build place.project.json -o build/AtelierCatalog.rbxl
node tools/opencloud/publish-place.mjs build/AtelierCatalog.rbxl --type Saved
node tools/opencloud/run-luau.mjs tools/opencloud/tests/cloud-smoke.luau --version <número impresso acima>
node tools/opencloud/run-luau.mjs tests/run.luau --version <número> --rewrite-repo-requires
```
