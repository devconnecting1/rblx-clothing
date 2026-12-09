# Instalação e configuração

Este guia leva o projeto do repositório até uma experiência publicada. O mundo
é o **Baseplate padrão** do Roblox: o projeto só adiciona scripts e interface.

## 1. Colocar o código no Roblox Studio

Escolha **uma** das opções. Para colocar o sistema num lugar que você já
tem, use a opção B (`rojo serve`) ou copie as três pastas (`ReplicatedStorage ⟩ Shared`,
`ServerScriptService ⟩ CatalogServer`, `StarterPlayer ⟩ StarterPlayerScripts ⟩ CatalogClient`)
do `dist/AtelierCatalog.rbxl` para o seu lugar.

### Opção A — arquivo pronto (sem ferramentas)

1. Abra `dist/AtelierCatalog.rbxl` no Roblox Studio. Ele contém um Baseplate
   idêntico ao template padrão (chão cinza + SpawnLocation) e todos os scripts.
2. **File ⟩ Publish to Roblox** para criar a experiência.

### Opção B — Rojo (recomendado para desenvolvimento)

```bash
rojo serve default.project.json      # com o plugin Rojo aberto no Studio: Connect
# ou
rojo build place.project.json -o dist/AtelierCatalog.rbxl
```

`default.project.json` sincroniza só os scripts para o Baseplate que já está
aberto; `place.project.json` gera o lugar completo.

## 2. Configurações no Studio (manuais, obrigatórias)

Abra **File ⟩ Experience Settings** (a experiência precisa estar publicada).

| Onde | Configuração | Por quê |
| --- | --- | --- |
| Security | **Allow Third Party Sales = ON** | Sem isso, itens de outros criadores não podem ser comprados na experiência (apenas vistos). Não é habilitado automaticamente. |
| Security | **Enable Studio Access to API Services = ON** | Permite testar DataStore (favoritos) no Studio. |
| Avatar | **Avatar type = Player choice** (ou R15) | Necessário para roupas em camadas (layered clothing) e para a troca R6/R15 fazer sentido. |
| Avatar | Deixe **Clothing / Accessories / Body parts** em "Player choice" | Se a experiência forçar partes do avatar, o try-on pode ser sobrescrito por essas regras. |

## 3. Escopo do catálogo (`src/shared/Config.luau`)

Mesma semântica do `Settings` do template oficial **UGC Homestore**:

| `DEFAULT_CREATOR_NAME` | `FETCH_CREATOR_NAME` | Resultado |
| --- | --- | --- |
| `""` | `false` | **Catálogo geral** do Marketplace (todos os criadores). Padrão deste projeto. |
| `"NomeDoCriador"` | `false` | Somente itens desse criador. |
| qualquer | `true` | Somente itens do dono da experiência (exige lugar publicado). |

## 4. Local de venda dos itens (Creator Dashboard)

O Roblox só deixa uma experiência vender um item se o **Sale Location** do item
permitir. A loja lê `SaleLocationType` da API e só habilita o botão de compra
quando a venda é possível aqui:

| SaleLocationType | Comportamento na loja |
| --- | --- |
| `ShopAndAllExperiences` (Marketplace and All Experiences) | Pode ser comprado (com *Allow Third Party Sales* ligado). |
| `ShopOnly` | "Disponível apenas no Marketplace" — sem botão de compra. |
| `MyExperiencesOnly` / `ShopAndMyExperiences` | Compra apenas se o criador do item for o dono desta experiência. |
| `ExperiencesById` / `ShopAndExperiencesById` / `ExperiencesDevApiOnly` | Compra somente se o criador incluiu esta experiência **e** o dono habilitou o item no **Creator Dashboard ⟩ (experiência) ⟩ Monetization ⟩ Avatar Items**. A API não expõe essa lista: adicione os IDs habilitados em `Config.ENABLED_BY_ID_ASSET_IDS` / `ENABLED_BY_ID_BUNDLE_IDS`. |

## 5. Comissões (processadas pela Roblox)

Conforme a página oficial *Marketplace fees and commissions*, numa compra
elegível feita **dentro** da experiência:

- 30% para o criador do item
- 40% para o dono da experiência (afiliado)
- 30% para a plataforma

O valor fica em custódia (escrow) por **30 dias**. Compras feitas fora da
experiência (site/app do Marketplace) **não** geram comissão para o dono da
experiência. O código não calcula nem registra comissões: ele apenas abre os
prompts oficiais; a divisão é feita pela Roblox.

## 6. MCP de desenvolvimento

Veja `tools/roblox-dev-mcp/README.md`. Em resumo:

```bash
npm --prefix tools/roblox-dev-mcp install
npm --prefix tools/roblox-dev-mcp run fetch-docs
```

O arquivo `.mcp.json` na raiz registra o servidor para o Claude Code.
