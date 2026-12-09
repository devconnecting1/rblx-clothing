# roblox-dev-mcp

Servidor MCP (Model Context Protocol) criado para desenvolver este projeto com
um assistente de IA sem "inventar" APIs: todas as consultas usam a referência
oficial da engine publicada pela Roblox no repositório público
[`Roblox/creator-docs`](https://github.com/Roblox/creator-docs).

## Ferramentas

| Ferramenta | O que faz |
| --- | --- |
| `roblox_api_lookup` | Classe/enum/datatype ou membro: assinatura, `Yields`/`Deprecated`, segurança e substituto não depreciado (ex.: `SearchCatalog` → `SearchCatalogAsync`). |
| `roblox_api_search` | Busca nomes de classes, enums e membros. |
| `check_deprecated_apis` | Varre `src/` e aponta chamadas depreciadas ou inexistentes e itens de enum inválidos. |
| `run_unit_tests` | Roda `tests/run.luau` com o Luau CLI. |
| `rojo_build` | Gera `build/AtelierCatalog.rbxm` ou `.rbxl`. |
| `luau_analyze` | Type-check com `luau-lsp` + definições do Roblox + sourcemap do Rojo. |
| `publish_checklist` | Revisa `Config.luau` e devolve `docs/PUBLISH_CHECKLIST.md`. |

## Instalação

```bash
npm --prefix tools/roblox-dev-mcp install
npm --prefix tools/roblox-dev-mcp run fetch-docs     # baixa a referência oficial (git sparse)
npm --prefix tools/roblox-dev-mcp run selftest       # chama todas as ferramentas uma vez
```

O `.mcp.json` na raiz do repositório registra o servidor no Claude Code
(`roblox-dev`). Para outros clientes MCP: comando `node`, argumento
`tools/roblox-dev-mcp/src/server.js`, variável `PROJECT_ROOT` apontando para a
raiz do repositório.

### Binários opcionais

| Variável | Padrão | Uso |
| --- | --- | --- |
| `LUAU_BIN` | `luau` | testes |
| `ROJO_BIN` | `rojo` | build e sourcemap |
| `LUAU_LSP_BIN` | `luau-lsp` | `luau_analyze` |
| `ROBLOX_DEFINITIONS` | `tools/roblox-dev-mcp/.cache/globalTypes.d.luau` | definições de tipos do Roblox (arquivo `scripts/globalTypes.None.d.luau` do repositório `JohnnyMorganz/luau-lsp`) |
| `ROBLOX_DOCS_DIR` | `tools/roblox-dev-mcp/.cache/creator-docs` | referência oficial |

Instalação dos binários: `rokit`/`aftman` ou `cargo install rojo`; `luau` e
`luau-lsp` têm releases no GitHub.

## Complemento: MCP oficial do Roblox Studio

A Roblox também publica um servidor MCP para o Studio
([`Roblox/studio-rust-mcp-server`](https://github.com/Roblox/studio-rust-mcp-server)),
que executa código e insere modelos no lugar aberto. Ele complementa este: este servidor cuida de documentação,
validação e build fora do Studio; o do Studio permite testar dentro do Studio.
