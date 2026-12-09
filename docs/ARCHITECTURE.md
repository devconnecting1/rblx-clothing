# Arquitetura

## Ponto de partida escolhido

| Referência | O que aproveitamos | Por que não copiar inteiro |
| --- | --- | --- |
| **UGC Homestore** (template oficial) | Semântica de configuração `DEFAULT_CREATOR_NAME` / `FETCH_CREATOR_NAME`, exigência de *Allow Third Party Sales*, regras de *sale location*, compra pelo prompt oficial. | É um lugar `.rbxl` com mapa, manequins e prédios próprios. O pedido é usar o **mundo padrão** e ter um catálogo geral com experimentação no próprio personagem. |
| **Simple Avatar Editor Demo** | Fluxo: buscar com `CatalogSearchParams`, aplicar `HumanoidDescription` no personagem, salvar via prompts do `AvatarEditorService`. | Demo mínima, sem validação no servidor, sem cache, sem compra. |

Resultado: arquitetura própria, modular, com Rojo, aplicando as APIs **não
depreciadas** atuais (`SearchCatalogAsync`, `GetItemDetailsAsync`,
`GetBatchItemDetailsAsync`, `ApplyDescriptionResetAsync`,
`CreateHumanoidModelFromDescriptionAsync`, `PlayerOwnsAssetAsync`,
`PlayerOwnsBundleAsync`, `GetProductInfoAsync`). Todas foram conferidas na
referência oficial (`Roblox/creator-docs`) e o MCP `check_deprecated_apis`
reverifica a cada mudança.

## Árvore

```
ReplicatedStorage
└─ Shared
   ├─ Config            ajustes (criador, limites, rate limits)
   ├─ Categories        9 categorias → filtros do CatalogSearchParams
   ├─ ItemNormalizer    resposta oficial → item compacto + elegibilidade de venda (puro)
   ├─ AvatarItemRules   tipo de asset → como vestir na HumanoidDescription (puro)
   └─ Net               lista única de remotes
ReplicatedStorage.Remotes   (criado pelo servidor em runtime)
ServerScriptService
└─ CatalogServer (Script — único ponto de entrada do servidor)
   ├─ Services
   │  ├─ ItemInfoService   cache de detalhes + orçamento global de requisições
   │  ├─ CatalogService    busca, cache compartilhado de páginas, sessões "carregar mais"
   │  ├─ TryOnService      try-on, restaurar, R6/R15
   │  ├─ PurchaseService   prompts oficiais + verificação de elegibilidade/posse
   │  └─ FavoritesService  favoritos (remotes)
   ├─ Data/FavoritesStore  DataStore com retry, debounce, read-only em falha
   └─ Validation           Validate (entrada do cliente), RateLimiter, Guard
StarterPlayer.StarterPlayerScripts
└─ CatalogClient (LocalScript — único ponto de entrada do cliente)
   ├─ Controllers/CatalogController   estado + rede
   └─ UI (Theme, Create, CatalogApp, ItemCard, AvatarPreview)
```

A UI é construída por código (ScreenGui `CatalogUI` em `PlayerGui`), o que
mantém tudo versionável em texto; por isso não há pastas `StarterGui` /
`UIAssets` separadas.

## Fluxos

**Busca:** cliente envia `{categoria, palavra-chave, preço mín/máx, ordenação,
incluirForaDeVenda}` → servidor sanitiza → chave de cache → `SearchCatalogAsync`
(uma vez por consulta, compartilhada entre jogadores, TTL 5 min) → itens
normalizados → sessão do jogador guarda a página seguinte e os IDs já vistos
(sem duplicados). O endpoint é limitado a 100 req/s **por experiência**; cada
servidor usa no máximo `SERVER_CATALOG_REQUESTS_PER_SECOND`.

**Experimentar:** cliente envia `(tipo, id)` → servidor resolve o item na API
oficial (nunca confia em nome/tipo do cliente) → lista de itens provados no
servidor → descrição = original + itens provados → `ApplyDescriptionResetAsync`.
Remover/restaurar reconstroem a descrição; o avatar real nunca é alterado.

**Comprar:** cliente pede → servidor verifica existência, *sale location*,
status de venda, `GetProductInfoAsync` quando a busca não trouxe a informação, e
posse (`PlayerOwns*Async`) → `PromptPurchase` / `PromptBundlePurchase` /
`PromptBulkPurchase` **no servidor** (recomendado pela doc para Limiteds) →
eventos `Prompt*PurchaseFinished` apenas atualizam a UI.

**Favoritos:** servidor guarda `{id, tipo, categoria, nome}` derivados da API;
máx. 200; `UpdateAsync` com debounce, flush em `PlayerRemoving` e `BindToClose`.
Se o carregamento falhar, a sessão fica *read-only* para nunca sobrescrever
dados salvos.

## Segurança

- Todo remote passa por `Guard.bind`: rate limit por jogador e ação, `pcall`
  (erros não vazam para o cliente).
- Toda entrada é validada (`Validate`): tipos, inteiros positivos, NaN/inf,
  UTF-8, tamanho de texto, listas fechadas.
- Nenhum dado persistente ou permissão depende de valores do cliente.
- Nenhuma moeda própria, nenhuma transação simulada, nenhum endpoint externo.
