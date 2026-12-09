# Checklist de testes antes da publicação

Legenda: **[auto]** já verificado automaticamente neste repositório ·
**[Studio]** testar em Play Solo no Studio · **[Publicado]** exige a experiência
publicada e/ou contas reais.

## A. Verificações automáticas (rodar a cada mudança)

- [auto] `luau tests/run.luau` — 31 testes das regras puras (elegibilidade de venda, regras de vestir, validação, rate limit, categorias).
- [auto] `rojo build default.project.json` e `place.project.json` — o projeto monta sem erros.
- [auto] MCP `check_deprecated_apis` — nenhuma API depreciada ou inexistente (comparado com a referência oficial `Roblox/creator-docs`).
- [auto] MCP `luau_analyze` — type-check com as definições do Roblox (quando `luau-lsp` estiver instalado).

## B. Configuração

- [ ] **Allow Third Party Sales** ligado (Experience Settings ⟩ Security).
- [ ] **Studio Access to API Services** ligado (para testar favoritos no Studio).
- [ ] Avatar type = Player choice (ou R15).
- [ ] `Config.DEFAULT_CREATOR_NAME` / `FETCH_CREATOR_NAME` revisados.
- [ ] IDs de itens "por experiência" habilitados no Creator Dashboard copiados para `Config.ENABLED_BY_ID_*`.

## C. Catálogo — [Studio]

- [ ] A interface abre ao entrar; o avatar aparece na prévia em até ~3 s.
- [ ] Cada categoria (Featured, Hair, Clothing, Accessories, Animation Packs, Body Parts, Faces, Bundles) carrega itens com miniatura, nome, criador, ID e preço.
- [ ] Busca por nome ("hair", "jacket") retorna resultados relevantes; Enter também busca.
- [ ] Filtro de preço mínimo/máximo funciona (inverter mín/máx não quebra).
- [ ] Cada opção de ordenação muda a ordem.
- [ ] "Carregar mais" e a rolagem até o fim trazem novos itens **sem repetir** cards.
- [ ] Busca sem resultados mostra o estado vazio; sem rede/erro mostra mensagem.
- [ ] "Mostrar fora de venda: Sim" exibe itens com selo "Fora de venda" e botão desativado.
- [ ] Itens `ShopOnly` aparecem com "Indisponível aqui" e o motivo.
- [ ] Clicar muito rápido em busca/carregar mais mostra "Calma!…" em vez de travar.

## D. Experimentar — [Studio]

- [ ] Provar cabelo substitui o cabelo atual; provar chapéu soma ao visual.
- [ ] Provar camiseta/jaqueta em camadas (R15) aparece corretamente sobre o corpo.
- [ ] Provar camisa/calça clássica, rosto, cabeça dinâmica e bundle de corpo.
- [ ] Provar Animation Pack muda a animação ao andar.
- [ ] Chips "Experimentando" listam os itens; ✕ remove só aquele item.
- [ ] "Restaurar" volta exatamente à aparência de entrada.
- [ ] Trocar para R6 e voltar para R15 (verificar se o personagem continua animando e a câmera segue — ver nota 1).
- [ ] Morrer/resetar mantém os itens experimentados após o respawn.
- [ ] Sair e entrar de novo: o avatar real **não** mudou (o try-on é só nesta sessão).

## E. Compras — [Studio] e [Publicado]

No Studio os prompts são de **teste** (nenhum Robux é cobrado). Para validar de verdade, use a experiência publicada.

- [ ] Botão de compra abre o **prompt oficial** do Roblox.
- [ ] Cancelar mostra "Compra cancelada"; nenhum estado muda.
- [ ] Concluir mostra "Compra concluída", o card vira "Adquirido ✓".
- [ ] Item já possuído: mensagem "Você já possui este item" (não abre prompt).
- [ ] Bundle abre o prompt de bundle.
- [ ] "Comprar visual" abre o prompt de compra em lote com os itens elegíveis (máx. 20) e informa os que ficaram de fora.
- [ ] [Publicado] Compra real de item de terceiro com *Allow Third Party Sales* ligado.
- [ ] [Publicado] Item `ShopAndExperiencesById` habilitado no Dashboard + `Config.ENABLED_BY_ID_*`.
- [ ] [Publicado] Item Limited/UGC Limited: prompt de cópia original (servidor) ou revenda.
- [ ] [Publicado, após dias] Creator Dashboard ⟩ Analytics/Economy mostra a comissão de afiliado como **pendente** (custódia de 30 dias).

## F. Favoritos — [Studio] com API Services

- [ ] ♡ adiciona, ♥ remove; a aba Favorites agrupa por categoria.
- [ ] Sair e entrar de novo: favoritos persistem.
- [ ] Sem acesso a API Services: aviso de que os favoritos não serão salvos (sessão read-only), sem erros.
- [ ] Provar e comprar a partir de Favorites funciona.

## G. Outfits — [Publicado]

- [ ] "Salvar outfit" abre o prompt oficial `PromptCreateOutfit`; Sucesso/Cancelamento mostram mensagens.
  Observação: a Roblox pode recusar outfits com itens não adquiridos — registre o comportamento observado.

## H. Dispositivos

- [ ] Studio ⟩ Device Emulator: celular retrato (prévia em cima, catálogo embaixo), celular paisagem, tablet, 1080p.
- [ ] Toque: girar o avatar arrastando; rolar a grade; botões com área de toque confortável.
- [ ] Botão "✦ Catálogo / ✕ Fechar" permite andar pelo mapa com a UI fechada.

## I. Desempenho / limites

- [ ] Servidor com 10+ jogadores de teste (Studio ⟩ Test ⟩ Clients and Servers): sem avisos de throttling no Output.
- [ ] Output sem erros vermelhos após 10 min navegando.

## Notas — o que só pode ser validado fora deste ambiente

1. **Troca R6/R15** usa `Players:CreateHumanoidModelFromDescriptionAsync` e
   substitui o personagem. Confirmar no Studio que o modelo gerado inclui o
   script `Animate` e que a câmera segue o novo personagem. Se não, desative com
   `Config.ALLOW_RIG_SWITCH = false`.
2. **SearchCatalogAsync no servidor**: a API não tem restrição de segurança para
   o servidor, mas o filtro "Recommended" é por usuário e não é usado.
3. **Glyph do Robux** (U+E002) nas fontes BuilderSans: conferir visualmente.
4. Comissões e custódia só aparecem em compras reais na experiência publicada.
