# Atelier — Catálogo de Avatar e Loja de Roupas para Roblox

Experiência Roblox em que o jogador navega pelo catálogo oficial (roupas,
cabelos, acessórios, pacotes de animação, partes do corpo, rostos, bundles),
**experimenta no próprio personagem** e **compra pelo prompt oficial da
Roblox**. O dono da experiência recebe a comissão de afiliado que a Roblox paga
sobre compras elegíveis feitas dentro da experiência (40% — ver
[docs/SETUP.md](docs/SETUP.md#5-comissões-processadas-pela-roblox)).

O mundo é o **Baseplate padrão**; o projeto adiciona apenas scripts e interface.

## O que está implementado

| Área | Implementação |
| --- | --- |
| Catálogo | `AvatarEditorService:SearchCatalogAsync` + `CatalogSearchParams`: busca por nome, 9 categorias, preço mín/máx, 6 ordenações, "mostrar fora de venda", paginação (botão + rolagem infinita), sem duplicados, cache compartilhado, orçamento de requisições, estados de carregamento/erro/vazio. |
| Card do item | Miniatura (`rbxthumb`), nome, criador (✓ verificado), ID, preço em Robux, selos LIMITED/BUNDLE, motivo quando não pode ser comprado. Nada é inventado: campo ausente na API fica ausente. |
| Experimentar | `HumanoidDescription` + `Humanoid:ApplyDescriptionResetAsync` no servidor: cabelos, acessórios, roupas clássicas e em camadas, rostos, cabeças dinâmicas, partes do corpo, bundles, pacotes de animação; remover item, restaurar original, trocar R6/R15, prévia 3D giratória. O avatar real **não** é alterado. |
| Compra | `MarketplaceService:PromptPurchase` / `PromptBundlePurchase` / `PromptBulkPurchase` ("Comprar visual") abertos **pelo servidor** após verificar existência, local de venda, status, posse. Cancelamento e sucesso tratados. Sem moeda falsa, sem transação simulada. |
| Favoritos | DataStore com validação no servidor, limite de 200, agrupados por categoria, persistentes entre sessões, provar/comprar a partir da aba. |
| Outfit | "Salvar outfit" via `AvatarEditorService:PromptCreateOutfit` (prompt oficial). |
| Interface | Identidade própria "Atelier", responsiva (lado a lado no PC; prévia em cima no celular retrato), `UIScale`, área segura de dispositivos, toasts. |
| Segurança | Remotes criados só pelo servidor, rate limit por jogador/ação, validação de toda entrada, `pcall` nos handlers. |
| MCP | `tools/roblox-dev-mcp`: consulta a referência oficial da API, detecta APIs depreciadas/inexistentes, roda testes, build Rojo, type-check, checklist. |

## Começar

1. Abra `dist/AtelierCatalog.rbxl` no Roblox Studio (ou `rojo serve`).
2. Publique e faça as configurações manuais de [docs/SETUP.md](docs/SETUP.md)
   — em especial **Allow Third Party Sales**.
3. Siga [docs/PUBLISH_CHECKLIST.md](docs/PUBLISH_CHECKLIST.md).

## Desenvolvimento

```bash
luau tests/run.luau                                   # testes das regras puras
rojo build place.project.json -o dist/AtelierCatalog.rbxl
npm --prefix tools/roblox-dev-mcp install && npm --prefix tools/roblox-dev-mcp run fetch-docs
npm --prefix tools/roblox-dev-mcp run selftest        # MCP: lookup, scan, testes, build
```

Arquitetura e decisões: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Publicação e testes na nuvem (sem PC)

Veja [docs/CLOUD.md](docs/CLOUD.md): publicação pelo GitHub Actions via Roblox Open Cloud e testes no motor real via Luau Execution.
